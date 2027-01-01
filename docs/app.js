(() => {
  'use strict';

  const STORAGE_SCRIPTS_KEY = 'lumina_pwa_scripts_v1';
  const STORAGE_SETTINGS_KEY = 'lumina_pwa_settings_v1';
  const STORAGE_ACTIVE_KEY = 'lumina_pwa_active_id_v1';

  const THEMES = {
    jade:     { bg: '#e7f1f0', text: '#112a27', accent: '#16796f' },
    jadeDark: { bg: '#0d2624', text: '#f0f9f8', accent: '#48c4b7' },
    obsidian: { bg: '#141720', text: '#ffffff', accent: '#48c4b7' },
    oled:     { bg: '#000000', text: '#f4f9f8', accent: '#48c4b7' },
    light:    { bg: '#ffffff', text: '#112a27', accent: '#16796f' }
  };

  const PIP_PRESETS = {
    banner: { width: 640, height: 280, label: '16:7 窄条' },
    wide:   { width: 640, height: 360, label: '16:9 横屏' },
    card:   { width: 560, height: 420, label: '4:3 紧凑' },
    tall:   { width: 480, height: 640, label: '3:4 竖版' }
  };

  const CATEGORIES = ['全部', '短视频口播', '直播脚本', '演讲汇报', '课程录制', '通用文稿'];

  const DEFAULT_SETTINGS = {
    scrollSpeed: 52,
    fontSize: 34,
    lineHeight: 1.55,
    horizontalPadding: 22,
    theme: 'jade',
    backgroundOpacity: 0.84,
    showReadingGuide: true,
    readingGuidePosition: 0.34,
    countdownSeconds: 3,
    isMirroredHorizontally: false,
    isMirroredVertically: false,
    pipAspect: 'banner',
    pipFontScale: 1.05,
    keepAliveAudio: true,
    showMiniVideo: false,
    cameraOverlayHeightVh: 34
  };

  const SAMPLE_SCRIPTS = [
    {
      id: 'sample-1',
      title: '短视频口播示例 · iPhone 悬浮提词',
      category: '短视频口播',
      isPinned: true,
      updatedAt: Date.now(),
      content: [
        '大家好，欢迎来到今天的分享！',
        '',
        '很多人在用 iPhone 拍口播视频时，最头疼的就是忘词、卡壳，或者低头看稿子导致眼神飘忽，看起来不够自然。',
        '',
        '现在用谨言提词器开启画中画悬浮模式，直接切回 iPhone 原生相机、抖音或者剪映开拍，把悬浮提词窗拖到前置镜头正下方。',
        '',
        '这样你一边自然看着镜头，一边顺着高亮参考线朗读，不仅一条过不 NG，还能随时轻点悬浮窗暂停和继续。',
        '',
        '如果你觉得这个工作流实用，记得点赞收藏，我们下期视频见！'
      ].join('\n')
    },
    {
      id: 'sample-2',
      title: '产品演示与汇报脚本模板',
      category: '演讲汇报',
      isPinned: false,
      updatedAt: Date.now() - 60000,
      content: [
        '各位朋友大家好，很高兴今天由我来演示这款全新的效率工具。',
        '',
        '过去一年里，我们观察到创作者把近一半的录制时间花在了反复背词和重录上。',
        '',
        '因此我们打造了免安装即开即用的悬浮提词体验：支持画中画跨 App 悬浮、镜像分光镜适配，以及内置镜头边看边拍。',
        '',
        '接下来，让我们直接进入实际演示环节。'
      ].join('\n')
    },
    {
      id: 'sample-3',
      title: '直播开场与福利播报话术',
      category: '直播脚本',
      isPinned: false,
      updatedAt: Date.now() - 120000,
      content: [
        '欢迎刚进入直播间的朋友们！新来的朋友左上角点个关注，今天给大家准备了三波专属福利。',
        '',
        '第一波福利三分钟后准时上架，平时日常价一百九十九，今天直播间限时九十九，顺丰包邮还带运费险。',
        '',
        '有任何尺码、颜色或使用场景问题都可以打在公屏上，主播看到都会一一回复。',
        '',
        '准备好了吗？倒数三、二、一，一号链接上车！'
      ].join('\n')
    }
  ];

  // State
  let scripts = loadScripts();
  let settings = loadSettings();
  let activeScriptId = loadActiveScriptId();
  let selectedCategory = '全部';
  let searchQuery = '';
  let editingScriptId = null;

  // Playback & PiP Runtime State
  let isPlaying = false;
  let progress = 0; // 0..1
  let isPiPActive = false;
  let countdownRemaining = 0;
  let countdownTimer = null;
  let lastTickTime = performance.now();
  let pipStream = null;
  let pipLayoutCacheKey = '';
  let pipWrappedLines = [];
  let pipMaxScroll = 1;
  let pipLastDrawTime = 0;
  let wakeLockSentinel = null;
  let keepAliveCtx = null;
  let keepAliveSource = null;
  let bgWorker = null;

  // Voice Follow State
  let speechRecognition = null;
  let isVoiceListening = false;
  let voiceNormChars = [];
  let voiceOrigMap = [];
  let voiceOrigLen = 1;
  let voiceCursor = 0;

  // Camera State
  let camStream = null;
  let camFacingMode = 'user';
  let mediaRecorder = null;
  let recordedChunks = [];
  let isRecording = false;
  let recStartMs = 0;
  let recTimerId = null;

  // DOM References
  const $ = (id) => document.getElementById(id);
  const pipCanvas = $('pipCanvas');
  const pipCtx = pipCanvas.getContext('2d');
  const pipVideo = $('pipVideo');
  const pipPreviewBar = $('pipPreviewBar');

  const stageCanvasWrap = $('stageCanvasWrap');
  const stageTextLayer = $('stageTextLayer');
  const stageGuideBand = $('stageGuideBand');
  const stageScriptSelect = $('stageScriptSelect');

  const camVideo = $('cameraPreview');
  const camOverlayBox = $('cameraOverlayBox');
  const camOverlayCanvas = $('camOverlayCanvas');
  const camTextLayer = $('camTextLayer');
  const camGuideBand = $('camGuideBand');

  // --- Persistence Helpers ---

  function loadScripts() {
    try {
      const raw = localStorage.getItem(STORAGE_SCRIPTS_KEY);
      if (raw) {
        const parsed = JSON.parse(raw);
        if (Array.isArray(parsed) && parsed.length > 0) {
          let migrated = false;
          parsed.forEach((item) => {
            if (item && item.id === 'sample-1' && typeof item.content === 'string' && item.content.includes('灵光提词器')) {
              item.content = item.content.replace(/灵光提词器/g, '谨言提词器');
              migrated = true;
            }
          });
          if (migrated) {
            localStorage.setItem(STORAGE_SCRIPTS_KEY, JSON.stringify(parsed));
          }
          return parsed;
        }
      }
    } catch (_) {}
    localStorage.setItem(STORAGE_SCRIPTS_KEY, JSON.stringify(SAMPLE_SCRIPTS));
    return JSON.parse(JSON.stringify(SAMPLE_SCRIPTS));
  }

  function saveScripts() {
    localStorage.setItem(STORAGE_SCRIPTS_KEY, JSON.stringify(scripts));
  }

  function loadSettings() {
    try {
      const raw = localStorage.getItem(STORAGE_SETTINGS_KEY);
      if (raw) {
        const merged = { ...DEFAULT_SETTINGS, ...JSON.parse(raw) };
        if (!THEMES[merged.theme] || !localStorage.getItem('jinyan_theme_v4')) {
          merged.theme = 'jade';
          localStorage.setItem('jinyan_theme_v4', '1');
          localStorage.setItem(STORAGE_SETTINGS_KEY, JSON.stringify(merged));
        }
        return merged;
      }
    } catch (_) {}
    localStorage.setItem('jinyan_theme_v4', '1');
    return { ...DEFAULT_SETTINGS };
  }

  function saveSettings() {
    localStorage.setItem(STORAGE_SETTINGS_KEY, JSON.stringify(settings));
  }

  function loadActiveScriptId() {
    const saved = localStorage.getItem(STORAGE_ACTIVE_KEY);
    if (saved && scripts.some((s) => s.id === saved)) return saved;
    return scripts[0]?.id || null;
  }

  function getActiveScript() {
    return scripts.find((s) => s.id === activeScriptId) || scripts[0] || null;
  }

  function setActiveScript(id, resetScroll = true) {
    activeScriptId = id;
    localStorage.setItem(STORAGE_ACTIVE_KEY, id);
    if (resetScroll) {
      progress = 0;
    }
    prepareVoiceIndex();
    invalidatePiPLayout();
    refreshAllTextViews();
    renderPiPFrame(true);
    renderScriptList();
  }

  // --- Utilities ---

  let toastTimer = null;
  function showToast(msg, duration = 2600) {
    const el = $('toast');
    el.textContent = msg;
    el.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => el.classList.remove('show'), duration);
  }

  function countSpokenStats(text) {
    const clean = (text || '').replace(/\s+/g, '');
    const chars = clean.length;
    const sec = chars > 0 ? Math.max(1, Math.ceil((chars / 210) * 60)) : 0;
    const min = Math.floor(sec / 60);
    const rem = sec % 60;
    const durationText = min > 0 ? `${min}分${String(rem).padStart(2, '0')}秒` : `${rem}秒`;
    return { chars, durationText };
  }

  function hexToRgba(hex, alpha) {
    const clean = hex.replace('#', '');
    const r = parseInt(clean.slice(0, 2), 16);
    const g = parseInt(clean.slice(2, 4), 16);
    const b = parseInt(clean.slice(4, 6), 16);
    return `rgba(${r}, ${g}, ${b}, ${alpha})`;
  }

  // --- Navigation ---

  function switchTab(tabName) {
    document.querySelectorAll('.tab-view').forEach((v) => v.classList.remove('active'));
    document.querySelectorAll('.tab-btn').forEach((b) => {
      b.classList.toggle('active', b.dataset.tab === tabName);
    });
    const target = $(`tab-${tabName}`);
    if (target) target.classList.add('active');

    if (tabName === 'camera') {
      startCamera();
    } else {
      stopCamera();
    }

    if (tabName === 'prompter' || tabName === 'camera') {
      requestAnimationFrame(() => updateScrollPositions());
    }
  }

  // --- Script Library Rendering & CRUD ---

  function renderCategoryChips() {
    const container = $('categoryChips');
    container.innerHTML = '';
    CATEGORIES.forEach((cat) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = `chip ${selectedCategory === cat ? 'active' : ''}`;
      btn.textContent = cat === '全部' ? `全部 (${scripts.length})` : cat;
      btn.addEventListener('click', () => {
        selectedCategory = cat;
        renderCategoryChips();
        renderScriptList();
      });
      container.appendChild(btn);
    });
  }

  function renderScriptList() {
    const list = $('scriptList');
    const q = searchQuery.trim().toLowerCase();
    const sorted = [...scripts].sort((a, b) => {
      if (!!a.isPinned !== !!b.isPinned) return a.isPinned ? -1 : 1;
      return (b.updatedAt || 0) - (a.updatedAt || 0);
    });

    const filtered = sorted.filter((s) => {
      const matchCat = selectedCategory === '全部' || s.category === selectedCategory;
      if (!matchCat) return false;
      if (!q) return true;
      return s.title.toLowerCase().includes(q) || s.content.toLowerCase().includes(q);
    });

    list.innerHTML = '';
    if (filtered.length === 0) {
      list.innerHTML = '<div style="text-align:center;padding:42px 16px;color:#52726e;">暂无匹配的文稿，点击右上角「新建」或「TXT」添加脚本。</div>';
    } else {
      filtered.forEach((script) => {
        const stats = countSpokenStats(script.content);
        const card = document.createElement('div');
        card.className = `script-card ${script.id === activeScriptId ? 'selected' : ''}`;

        const snippet = script.content.replace(/\s+/g, ' ').trim() || '暂无正文内容...';
        card.innerHTML = `
          <div class="script-card-head">
            <h3 class="script-card-title">${script.isPinned ? '📌 ' : ''}${escapeHtml(script.title)}</h3>
            <div style="display:flex;gap:6px;flex-shrink:0;">
              <button class="pill-btn sm" data-act="pin" type="button">${script.isPinned ? '取消置顶' : '置顶'}</button>
              <button class="pill-btn sm" data-act="edit" type="button">编辑</button>
              <button class="pill-btn sm danger" data-act="del" type="button">删</button>
            </div>
          </div>
          <div class="script-meta">${escapeHtml(script.category || '通用文稿')} · ${stats.chars} 字 · 预计 ${stats.durationText}</div>
          <p class="script-snippet">${escapeHtml(snippet)}</p>
          <div class="script-card-actions">
            <button class="pill-btn" data-act="stage" type="button">▶ 提词</button>
            <button class="pill-btn primary" data-act="pip" type="button">⧉ 悬浮画中画</button>
            <button class="pill-btn" data-act="cam" type="button">🎥 开拍</button>
          </div>
        `;

        card.querySelector('[data-act="pin"]').addEventListener('click', (e) => {
          e.stopPropagation();
          script.isPinned = !script.isPinned;
          script.updatedAt = Date.now();
          saveScripts();
          renderScriptList();
        });
        card.querySelector('[data-act="edit"]').addEventListener('click', (e) => {
          e.stopPropagation();
          openEditorModal(script);
        });
        card.querySelector('[data-act="del"]').addEventListener('click', (e) => {
          e.stopPropagation();
          if (!confirm(`确认删除文稿「${script.title}」？`)) return;
          scripts = scripts.filter((item) => item.id !== script.id);
          saveScripts();
          if (activeScriptId === script.id) {
            activeScriptId = scripts[0]?.id || null;
          }
          renderCategoryChips();
          renderScriptList();
          refreshAllTextViews();
        });
        card.querySelector('[data-act="stage"]').addEventListener('click', () => {
          setActiveScript(script.id, script.id !== activeScriptId);
          switchTab('prompter');
        });
        card.querySelector('[data-act="pip"]').addEventListener('click', () => {
          setActiveScript(script.id, script.id !== activeScriptId);
          switchTab('prompter');
          togglePiP(true);
        });
        card.querySelector('[data-act="cam"]').addEventListener('click', () => {
          setActiveScript(script.id, script.id !== activeScriptId);
          switchTab('camera');
        });

        list.appendChild(card);
      });
    }

    // Update script dropdown in stage
    stageScriptSelect.innerHTML = '';
    sorted.forEach((s) => {
      const opt = document.createElement('option');
      opt.value = s.id;
      opt.textContent = s.title;
      opt.selected = s.id === activeScriptId;
      stageScriptSelect.appendChild(opt);
    });
  }

  function escapeHtml(str) {
    return String(str || '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  // --- Editor Modal ---

  function openEditorModal(script = null) {
    editingScriptId = script ? script.id : null;
    $('editorModalTitle').textContent = script ? '编辑文稿' : '新建文稿';
    $('editTitle').value = script ? script.title : '';
    $('editCategory').value = script ? (script.category || '短视频口播') : '短视频口播';
    $('editContent').value = script ? script.content : '';
    updateEditorStats();
    $('editorModal').classList.add('open');
  }

  function closeEditorModal() {
    $('editorModal').classList.remove('open');
  }

  function updateEditorStats() {
    const st = countSpokenStats($('editContent').value);
    $('editorStats').textContent = `${st.chars} 字 · 预计 ${st.durationText}`;
  }

  function saveEditorScript(launchPrompter) {
    const content = $('editContent').value;
    let title = $('editTitle').value.trim();
    if (!title) {
      const firstLine = content.split(/\r?\n/).find((l) => l.trim()) || '未命名文稿';
      title = firstLine.trim().slice(0, 22);
    }
    const category = $('editCategory').value;

    let savedId = editingScriptId;
    if (editingScriptId) {
      const target = scripts.find((s) => s.id === editingScriptId);
      if (target) {
        target.title = title;
        target.content = content;
        target.category = category;
        target.updatedAt = Date.now();
      }
    } else {
      savedId = 's_' + Date.now() + '_' + Math.random().toString(36).slice(2, 6);
      scripts.unshift({
        id: savedId,
        title,
        content,
        category,
        isPinned: false,
        updatedAt: Date.now()
      });
    }

    saveScripts();
    renderCategoryChips();
    setActiveScript(savedId, true);
    closeEditorModal();
    showToast('文稿已保存');
    if (launchPrompter) {
      switchTab('prompter');
    }
  }

  // --- Teleprompter DOM Stage & Camera Overlay Rendering ---

  function refreshAllTextViews() {
    const script = getActiveScript();
    const text = script?.content?.trim()
      ? script.content
      : '当前文稿为空，请返回「文稿」页编辑或导入台词。';
    const theme = THEMES[settings.theme] || THEMES.jade;

    // Stage styles
    stageCanvasWrap.style.background = theme.bg;
    const fadeTop = stageCanvasWrap.querySelector('.stage-fade-top');
    const fadeBot = stageCanvasWrap.querySelector('.stage-fade-bottom');
    if (fadeTop) fadeTop.style.background = `linear-gradient(to bottom, ${hexToRgba(theme.bg, 0.94)}, ${hexToRgba(theme.bg, 0)})`;
    if (fadeBot) fadeBot.style.background = `linear-gradient(to top, ${hexToRgba(theme.bg, 0.94)}, ${hexToRgba(theme.bg, 0)})`;
    stageTextLayer.textContent = text;
    stageTextLayer.style.color = theme.text;
    stageTextLayer.style.fontSize = `${settings.fontSize}px`;
    stageTextLayer.style.lineHeight = String(settings.lineHeight);
    stageTextLayer.style.paddingLeft = `${settings.horizontalPadding}px`;
    stageTextLayer.style.paddingRight = `${settings.horizontalPadding}px`;

    stageGuideBand.style.display = settings.showReadingGuide ? 'flex' : 'none';
    stageGuideBand.style.borderColor = hexToRgba(theme.accent, 0.45);
    stageGuideBand.style.background = hexToRgba(theme.accent, 0.14);
    stageGuideBand.querySelectorAll('.guide-arrow').forEach((a) => (a.style.color = theme.accent));

    // Camera overlay styles
    $('camScriptTitle').textContent = script?.title || '未选择文稿';
    camOverlayCanvas.style.background = hexToRgba(theme.bg, settings.backgroundOpacity);
    camTextLayer.textContent = text;
    camTextLayer.style.color = theme.text;
    camTextLayer.style.fontSize = `${Math.max(16, Math.round(settings.fontSize * 0.72))}px`;
    camTextLayer.style.lineHeight = String(settings.lineHeight);
    camTextLayer.style.paddingLeft = `${Math.min(18, settings.horizontalPadding)}px`;
    camTextLayer.style.paddingRight = `${Math.min(18, settings.horizontalPadding)}px`;

    camGuideBand.style.display = settings.showReadingGuide ? 'flex' : 'none';
    camGuideBand.style.borderColor = hexToRgba(theme.accent, 0.45);
    camGuideBand.style.background = hexToRgba(theme.accent, 0.14);
    camGuideBand.querySelectorAll('.guide-arrow').forEach((a) => (a.style.color = theme.accent));

    camOverlayBox.style.height = `${settings.cameraOverlayHeightVh}vh`;

    updateScrollPositions();
    invalidatePiPLayout();
    renderPiPFrame(true);
  }

  function updateScrollPositions() {
    const clamped = Math.min(Math.max(progress, 0), 1);
    const scaleX = settings.isMirroredHorizontally ? -1 : 1;
    const scaleY = settings.isMirroredVertically ? -1 : 1;

    // 1. Main stage
    const stageH = stageCanvasWrap.clientHeight || window.innerHeight;
    const stageGuideY = stageH * settings.readingGuidePosition;
    const stageBandH = settings.fontSize * settings.lineHeight * 1.15;
    stageGuideBand.style.top = `${stageGuideY - stageBandH * 0.15}px`;
    stageGuideBand.style.height = `${stageBandH}px`;

    const stageTextH = Math.max(1, stageTextLayer.scrollHeight - settings.fontSize * 0.8);
    const stageY = stageGuideY - clamped * stageTextH;
    stageTextLayer.style.transform = `translate3d(0, ${stageY.toFixed(1)}px, 0) scale(${scaleX}, ${scaleY})`;

    // 2. Camera overlay
    const camH = camOverlayCanvas.clientHeight || 160;
    const camGuideY = camH * Math.min(Math.max(settings.readingGuidePosition, 0.24), 0.48);
    const camFont = Math.max(16, Math.round(settings.fontSize * 0.72));
    const camBandH = camFont * settings.lineHeight * 1.15;
    camGuideBand.style.top = `${camGuideY - camBandH * 0.15}px`;
    camGuideBand.style.height = `${camBandH}px`;

    const camTextH = Math.max(1, camTextLayer.scrollHeight - camFont * 0.8);
    const camY = camGuideY - clamped * camTextH;
    camTextLayer.style.transform = `translate3d(0, ${camY.toFixed(1)}px, 0) scale(${scaleX}, ${scaleY})`;

    // 3. Progress HUD
    $('progressPercent').textContent = `${Math.round(clamped * 100)}%`;
    $('progressSlider').value = String(Math.round(clamped * 1000));
  }

  // --- High-Performance Offscreen Canvas PiP Renderer ---

  function invalidatePiPLayout() {
    pipLayoutCacheKey = '';
  }

  function ensurePiPLayout(width, height) {
    const script = getActiveScript();
    const text = script?.content?.trim()
      ? script.content
      : '请在谨言提词器中选择或新建文稿。';
    const fontPx = Math.min(64, Math.max(20, Math.round(settings.fontSize * settings.pipFontScale * 0.92)));
    const lineStep = Math.round(fontPx * settings.lineHeight);
    const padX = Math.min(Math.round(width * 0.12), Math.max(18, Math.round(settings.horizontalPadding * 1.05)));
    const key = `${width}x${height}|${fontPx}|${lineStep}|${padX}|${text}`;

    if (key === pipLayoutCacheKey) {
      return { fontPx, lineStep, padX };
    }
    pipLayoutCacheKey = key;

    pipCtx.font = `600 ${fontPx}px -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif`;
    const maxW = Math.max(120, width - padX * 2);
    pipWrappedLines = wrapTextForCanvas(pipCtx, text, maxW);
    pipMaxScroll = Math.max(1, (pipWrappedLines.length - 1) * lineStep + fontPx * 0.5);
    return { fontPx, lineStep, padX };
  }

  function wrapTextForCanvas(ctx, text, maxWidth) {
    const result = [];
    const paragraphs = String(text || '').split(/\r?\n/);

    for (const para of paragraphs) {
      if (!para.trim()) {
        result.push('');
        continue;
      }
      // Split into CJK single chars or Latin/digit word chunks so both Chinese and English wrap cleanly
      const tokens = para.match(/[A-Za-z0-9_.,!?;:'"()-]+\s*|./gu) || [];
      let line = '';
      for (const token of tokens) {
        const candidate = line + token;
        if (line && ctx.measureText(candidate).width > maxWidth) {
          result.push(line.trimEnd());
          line = token.trimStart();
        } else {
          line = candidate;
        }
      }
      if (line) result.push(line.trimEnd());
    }

    return result.length ? result : [''];
  }

  function renderPiPFrame(force = false) {
    const now = performance.now();
    if (!force && !isPlaying && !isPiPActive && countdownRemaining === 0) return;
    if (!force && now - pipLastDrawTime < 28) return;
    pipLastDrawTime = now;

    const preset = PIP_PRESETS[settings.pipAspect] || PIP_PRESETS.banner;
    if (pipCanvas.width !== preset.width || pipCanvas.height !== preset.height) {
      pipCanvas.width = preset.width;
      pipCanvas.height = preset.height;
      invalidatePiPLayout();
    }

    const w = pipCanvas.width;
    const h = pipCanvas.height;
    const theme = THEMES[settings.theme] || THEMES.jade;
    const { fontPx, lineStep, padX } = ensurePiPLayout(w, h);
    const guideY = h * Math.min(Math.max(settings.readingGuidePosition, 0.2), 0.6);
    const scrollPx = Math.min(Math.max(progress, 0), 1) * pipMaxScroll;

    // 1. Background
    pipCtx.fillStyle = theme.bg;
    pipCtx.fillRect(0, 0, w, h);

    // 2. Reading guide band
    if (settings.showReadingGuide) {
      const bandH = Math.round(fontPx * 1.48);
      const bandTop = guideY - bandH * 0.45;
      pipCtx.fillStyle = hexToRgba(theme.accent, 0.14);
      pipCtx.fillRect(0, bandTop, w, bandH);

      pipCtx.strokeStyle = hexToRgba(theme.accent, 0.45);
      pipCtx.lineWidth = 1.5;
      pipCtx.beginPath();
      pipCtx.moveTo(0, bandTop);
      pipCtx.lineTo(w, bandTop);
      pipCtx.moveTo(0, bandTop + bandH);
      pipCtx.lineTo(w, bandTop + bandH);
      pipCtx.stroke();

      // Left / Right pointers
      const m = Math.max(8, Math.min(13, fontPx * 0.32));
      const cy = bandTop + bandH * 0.5;
      pipCtx.fillStyle = theme.accent;
      pipCtx.beginPath();
      pipCtx.moveTo(4, cy - m * 0.6);
      pipCtx.lineTo(4 + m, cy);
      pipCtx.lineTo(4, cy + m * 0.6);
      pipCtx.closePath();
      pipCtx.fill();

      pipCtx.beginPath();
      pipCtx.moveTo(w - 4, cy - m * 0.6);
      pipCtx.lineTo(w - 4 - m, cy);
      pipCtx.lineTo(w - 4, cy + m * 0.6);
      pipCtx.closePath();
      pipCtx.fill();
    }

    // 3. Draw visible lines with optional mirror transform
    pipCtx.save();
    if (settings.isMirroredHorizontally) {
      pipCtx.translate(w, 0);
      pipCtx.scale(-1, 1);
    }
    if (settings.isMirroredVertically) {
      pipCtx.translate(0, h);
      pipCtx.scale(1, -1);
    }

    pipCtx.font = `600 ${fontPx}px -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif`;
    pipCtx.textBaseline = 'middle';
    pipCtx.fillStyle = theme.text;

    const firstVisible = Math.max(0, Math.floor((scrollPx - guideY - lineStep) / lineStep));
    const lastVisible = Math.min(pipWrappedLines.length - 1, Math.ceil((scrollPx + h - guideY + lineStep) / lineStep));

    for (let i = firstVisible; i <= lastVisible; i++) {
      const y = guideY + i * lineStep - scrollPx;
      if (y < -lineStep || y > h + lineStep) continue;
      const alreadyRead = y < guideY - lineStep * 0.55;
      pipCtx.globalAlpha = alreadyRead ? 0.42 : 1.0;
      pipCtx.fillText(pipWrappedLines[i], padX, y);
    }
    pipCtx.restore();
    pipCtx.globalAlpha = 1.0;

    // 4. Edge fade vignettes
    const fadeH = Math.min(44, h * 0.16);
    const topGrad = pipCtx.createLinearGradient(0, 0, 0, fadeH);
    topGrad.addColorStop(0, hexToRgba(theme.bg, 0.92));
    topGrad.addColorStop(1, hexToRgba(theme.bg, 0));
    pipCtx.fillStyle = topGrad;
    pipCtx.fillRect(0, 0, w, fadeH);

    const botGrad = pipCtx.createLinearGradient(0, h - fadeH, 0, h);
    botGrad.addColorStop(0, hexToRgba(theme.bg, 0));
    botGrad.addColorStop(1, hexToRgba(theme.bg, 0.92));
    pipCtx.fillStyle = botGrad;
    pipCtx.fillRect(0, h - fadeH, w, fadeH);

    // 5. Top progress bar
    pipCtx.fillStyle = hexToRgba(theme.accent, 0.2);
    pipCtx.fillRect(0, 0, w, 4);
    pipCtx.fillStyle = theme.accent;
    pipCtx.fillRect(0, 0, w * Math.min(Math.max(progress, 0), 1), 4);

    // 6. Countdown or Paused / Voice Badge
    if (countdownRemaining > 0) {
      pipCtx.fillStyle = 'rgba(0,0,0,0.58)';
      pipCtx.fillRect(0, 0, w, h);
      const r = Math.min(w, h) * 0.24;
      pipCtx.beginPath();
      pipCtx.arc(w / 2, h / 2, r, 0, Math.PI * 2);
      pipCtx.fillStyle = hexToRgba(theme.accent, 0.25);
      pipCtx.fill();
      pipCtx.strokeStyle = theme.accent;
      pipCtx.lineWidth = 4;
      pipCtx.stroke();

      pipCtx.fillStyle = '#ffffff';
      pipCtx.font = `800 ${Math.round(r * 1.15)}px -apple-system, sans-serif`;
      pipCtx.textAlign = 'center';
      pipCtx.textBaseline = 'middle';
      pipCtx.fillText(String(countdownRemaining), w / 2, h / 2 + 2);
      pipCtx.textAlign = 'left';
    } else if (isVoiceListening) {
      drawPiPBadge('语音跟随中', '#16796f', w);
    } else if (!isPlaying) {
      drawPiPBadge(`已暂停 · ${(settings.scrollSpeed / 52).toFixed(1)}x`, 'rgba(17,42,39,0.78)', w);
    }
  }

  function drawPiPBadge(label, fill, canvasW) {
    pipCtx.save();
    pipCtx.font = '600 15px -apple-system, "PingFang SC", sans-serif';
    const textW = pipCtx.measureText(label).width;
    const bw = textW + 20;
    const bh = 28;
    const x = canvasW - bw - 12;
    const y = 12;
    pipCtx.fillStyle = fill;
    roundRectPath(pipCtx, x, y, bw, bh, bh / 2);
    pipCtx.fill();
    pipCtx.fillStyle = '#ffffff';
    pipCtx.textBaseline = 'middle';
    pipCtx.fillText(label, x + 10, y + bh / 2 + 0.5);
    pipCtx.restore();
  }

  function roundRectPath(ctx, x, y, w, h, r) {
    ctx.beginPath();
    ctx.moveTo(x + r, y);
    ctx.arcTo(x + w, y, x + w, y + h, r);
    ctx.arcTo(x + w, y + h, x, y + h, r);
    ctx.arcTo(x, y + h, x, y, r);
    ctx.arcTo(x, y, x + w, y, r);
    ctx.closePath();
  }

  // --- Picture-in-Picture Stream & Background Keep-Alive ---

  function ensurePiPStream() {
    renderPiPFrame(true);
    if (!pipStream) {
      const captureFn = pipCanvas.captureStream || pipCanvas.mozCaptureStream;
      if (typeof captureFn === 'function') {
        pipStream = captureFn.call(pipCanvas, 30);
        pipVideo.srcObject = pipStream;
      }
    }
  }

  function prewarmPiPVideo() {
    ensurePiPStream();
    if (pipVideo.paused) {
      pipVideo.play().catch(() => {});
    }
  }

  function startKeepAliveAudio() {
    if (!settings.keepAliveAudio) return;
    try {
      const AudioCtx = window.AudioContext || window.webkitAudioContext;
      if (!AudioCtx) return;
      if (!keepAliveCtx) {
        keepAliveCtx = new AudioCtx();
      }
      if (keepAliveCtx.state === 'suspended') {
        keepAliveCtx.resume().catch(() => {});
      }
      if (!keepAliveSource) {
        const buffer = keepAliveCtx.createBuffer(1, keepAliveCtx.sampleRate, keepAliveCtx.sampleRate);
        const data = buffer.getChannelData(0);
        for (let i = 0; i < data.length; i++) {
          data[i] = 1e-7; // Near-inaudible DC signal to keep iOS Safari background thread active
        }
        const src = keepAliveCtx.createBufferSource();
        src.buffer = buffer;
        src.loop = true;
        src.connect(keepAliveCtx.destination);
        src.start();
        keepAliveSource = src;
      }
    } catch (_) {}
  }

  function stopKeepAliveAudio() {
    try {
      if (keepAliveSource) {
        keepAliveSource.stop();
        keepAliveSource.disconnect();
        keepAliveSource = null;
      }
    } catch (_) {}
  }

  function startBackgroundWorkerTicker() {
    if (bgWorker) return;
    try {
      const blob = new Blob(['setInterval(() => postMessage(1), 33);'], { type: 'application/javascript' });
      const url = URL.createObjectURL(blob);
      bgWorker = new Worker(url);
      bgWorker.onmessage = () => {
        if (document.hidden || isPiPActive) {
          stepEngine(performance.now());
        }
      };
    } catch (_) {
      setInterval(() => {
        if (document.hidden || isPiPActive) {
          stepEngine(performance.now());
        }
      }, 33);
    }
  }

  async function requestWakeLock() {
    try {
      if ('wakeLock' in navigator && !wakeLockSentinel) {
        wakeLockSentinel = await navigator.wakeLock.request('screen');
        wakeLockSentinel.addEventListener('release', () => { wakeLockSentinel = null; });
      }
    } catch (_) {}
  }

  function releaseWakeLock() {
    try {
      if (wakeLockSentinel) {
        wakeLockSentinel.release();
        wakeLockSentinel = null;
      }
    } catch (_) {}
  }

  async function togglePiP(forceEnter = false) {
    ensurePiPStream();
    startBackgroundWorkerTicker();
    if (settings.keepAliveAudio) startKeepAliveAudio();

    if (pipVideo.paused) {
      try {
        await pipVideo.play();
      } catch (err) {
        showToast('请再次点击「画中画」按钮以激活视频流');
      }
    }

    if (pipVideo.readyState < 1) {
      await new Promise((resolve) => {
        const timer = setTimeout(resolve, 400);
        pipVideo.addEventListener('loadedmetadata', () => {
          clearTimeout(timer);
          resolve();
        }, { once: true });
      });
    }

    // 1. iOS Safari native PiP API
    if (typeof pipVideo.webkitSetPresentationMode === 'function') {
      const supported = !pipVideo.webkitSupportsPresentationMode ||
        pipVideo.webkitSupportsPresentationMode('picture-in-picture');
      if (supported) {
        const currentlyPiP = pipVideo.webkitPresentationMode === 'picture-in-picture';
        if (forceEnter && currentlyPiP) return;
        try {
          pipVideo.webkitSetPresentationMode(currentlyPiP ? 'inline' : 'picture-in-picture');
          return;
        } catch (e) {
          console.warn('webkitSetPresentationMode error:', e);
        }
      }
    }

    // 2. Standard W3C PiP API (iPadOS / macOS / Chrome / Edge)
    if (document.pictureInPictureEnabled && typeof pipVideo.requestPictureInPicture === 'function') {
      try {
        if (document.pictureInPictureElement) {
          if (!forceEnter) await document.exitPictureInPicture();
        } else {
          await pipVideo.requestPictureInPicture();
        }
        return;
      } catch (e) {
        console.warn('requestPictureInPicture error:', e);
      }
    }

    // 3. Fallback: expose visible inline <video controls>
    settings.showMiniVideo = true;
    saveSettings();
    syncSettingsUI();
    showToast('请在 iPhone 自带 Safari 中打开以启用一键画中画（已开启右上角视频窗备用）', 4200);
  }

  function updatePiPStateUI(active) {
    isPiPActive = active;
    const btn = $('btnTogglePiP');
    btn.textContent = active ? '⧉ 悬浮中' : '⧉ 画中画';
    btn.classList.toggle('success', active);
    btn.classList.toggle('primary', !active);
    $('pipActiveBanner').style.display = active ? 'flex' : 'none';
    $('heroPiPTitle').textContent = active ? '画中画悬浮窗正在运行' : 'iPhone 画中画悬浮提词（免安装）';
    if (active) {
      requestWakeLock();
      renderPiPFrame(true);
    } else if (!isPlaying) {
      releaseWakeLock();
    }
  }

  // Bind PiP lifecycle & native PiP window play/pause sync
  pipVideo.addEventListener('webkitpresentationmodechanged', () => {
    const active = pipVideo.webkitPresentationMode === 'picture-in-picture';
    updatePiPStateUI(active);
    if (active && pipVideo.paused) {
      pipVideo.play().catch(() => {});
    }
  });
  pipVideo.addEventListener('enterpictureinpicture', () => updatePiPStateUI(true));
  pipVideo.addEventListener('leavepictureinpicture', () => updatePiPStateUI(false));

  // Sync user tapping Play/Pause inside the floating PiP window directly to teleprompter scrolling!
  pipVideo.addEventListener('pause', () => {
    const inPiP = pipVideo.webkitPresentationMode === 'picture-in-picture' ||
      document.pictureInPictureElement === pipVideo;
    if (inPiP && isPlaying) {
      pausePlayback();
    }
  });
  pipVideo.addEventListener('play', () => {
    const inPiP = pipVideo.webkitPresentationMode === 'picture-in-picture' ||
      document.pictureInPictureElement === pipVideo;
    if (inPiP && !isPlaying && countdownRemaining === 0) {
      playImmediately();
    }
  });

  // --- Playback Engine Loop ---

  function stepEngine(now) {
    const dt = Math.min(Math.max((now - lastTickTime) / 1000, 0), 0.12);
    lastTickTime = now;

    if (isPlaying && countdownRemaining === 0 && !isVoiceListening) {
      const refScrollSpan = Math.max(240, pipMaxScroll);
      const deltaProgress = (settings.scrollSpeed * dt) / refScrollSpan;
      progress += deltaProgress;
      if (progress >= 1) {
        progress = 1;
        pausePlayback();
        showToast('文稿已滚动至结尾');
      }
      if (!document.hidden) {
        updateScrollPositions();
      }
      renderPiPFrame(false);
    } else if (isPiPActive && now - pipLastDrawTime >= 850) {
      // Heartbeat frame while paused in PiP so Safari keeps stream alive
      renderPiPFrame(true);
    }
  }

  function rafLoop(now) {
    if (!document.hidden) {
      stepEngine(now);
    }
    requestAnimationFrame(rafLoop);
  }

  function togglePlayPause() {
    if (countdownRemaining > 0) {
      cancelCountdown();
      return;
    }
    if (isPlaying) {
      pausePlayback();
    } else {
      startWithCountdown();
    }
  }

  function startWithCountdown(onStarted = null) {
    const secs = Number(settings.countdownSeconds) || 0;
    if (secs <= 0 || isPlaying) {
      playImmediately();
      if (onStarted) onStarted();
      return;
    }
    cancelCountdown();
    countdownRemaining = secs;
    $('countdownNum').textContent = String(secs);
    $('countdownOverlay').classList.add('visible');
    renderPiPFrame(true);

    countdownTimer = setInterval(() => {
      countdownRemaining -= 1;
      if (countdownRemaining <= 0) {
        cancelCountdown();
        playImmediately();
        if (onStarted) onStarted();
      } else {
        $('countdownNum').textContent = String(countdownRemaining);
        renderPiPFrame(true);
      }
    }, 1000);
  }

  function cancelCountdown() {
    if (countdownTimer) {
      clearInterval(countdownTimer);
      countdownTimer = null;
    }
    countdownRemaining = 0;
    $('countdownOverlay').classList.remove('visible');
    renderPiPFrame(true);
  }

  function playImmediately() {
    cancelCountdown();
    if (progress >= 0.995) {
      progress = 0;
      syncVoiceCursorFromProgress();
    }
    isPlaying = true;
    lastTickTime = performance.now();
    $('btnPlayPause').textContent = '⏸';
    $('btnCamPlayScript').textContent = '⏸ 暂停词';
    requestWakeLock();
    if (isPiPActive && pipVideo.paused) {
      pipVideo.play().catch(() => {});
    }
    renderPiPFrame(true);
  }

  function pausePlayback() {
    cancelCountdown();
    isPlaying = false;
    $('btnPlayPause').textContent = '▶';
    $('btnCamPlayScript').textContent = '▶ 滚台词';
    if (!isPiPActive) releaseWakeLock();
    renderPiPFrame(true);
  }

  function skipBySeconds(seconds) {
    const refScrollSpan = Math.max(240, pipMaxScroll);
    const delta = (seconds * settings.scrollSpeed) / refScrollSpan;
    progress = Math.min(Math.max(progress + delta, 0), 1);
    syncVoiceCursorFromProgress();
    updateScrollPositions();
    renderPiPFrame(true);
  }

  function resetToTop() {
    cancelCountdown();
    progress = 0;
    syncVoiceCursorFromProgress();
    updateScrollPositions();
    renderPiPFrame(true);
  }

  // --- Voice Follow (Web Speech API) ---

  function isMatchableChar(ch) {
    return /[\u4e00-\u9fffA-Za-z0-9]/.test(ch);
  }

  function prepareVoiceIndex() {
    const text = getActiveScript()?.content || '';
    voiceOrigLen = Math.max(1, text.length);
    voiceNormChars = [];
    voiceOrigMap = [];
    for (let i = 0; i < text.length; i++) {
      if (isMatchableChar(text[i])) {
        voiceNormChars.push(text[i].toLowerCase());
        voiceOrigMap.push(i);
      }
    }
    syncVoiceCursorFromProgress();
  }

  function syncVoiceCursorFromProgress() {
    if (!voiceNormChars.length) {
      voiceCursor = 0;
      return;
    }
    voiceCursor = Math.round(Math.min(Math.max(progress, 0), 1) * (voiceNormChars.length - 1));
  }

  function matchSpokenTranscript(transcript) {
    if (!voiceNormChars.length) return null;
    const spoken = [];
    for (const ch of transcript) {
      if (isMatchableChar(ch)) spoken.push(ch.toLowerCase());
    }
    if (spoken.length < 2) return null;

    const tail = spoken.slice(-Math.min(10, spoken.length));
    const winStart = Math.max(0, voiceCursor - 4);
    const winEnd = Math.min(voiceNormChars.length - 1, voiceCursor + 55);
    let bestScore = 0;
    let bestEnd = voiceCursor;

    for (let end = winStart; end <= winEnd; end++) {
      const start = Math.max(winStart, end - tail.length - 2);
      let matched = 0;
      let idx = start;
      for (const ch of tail) {
        while (idx <= end) {
          if (voiceNormChars[idx] === ch) {
            matched += 1;
            idx += 1;
            break;
          }
          idx += 1;
        }
      }
      if (matched < Math.min(2, tail.length)) continue;
      const ratio = matched / tail.length;
      const penalty = Math.max(0, end - voiceCursor) * 0.008;
      const score = ratio - penalty;
      if (score > bestScore) {
        bestScore = score;
        bestEnd = end;
      }
    }

    const threshold = tail.length <= 3 ? 0.62 : 0.48;
    if (bestScore >= threshold && bestEnd >= voiceCursor) {
      voiceCursor = bestEnd;
      return Math.min(Math.max(voiceOrigMap[bestEnd] / voiceOrigLen, 0), 1);
    }
    return null;
  }

  function toggleVoiceFollow() {
    if (isVoiceListening) {
      stopVoiceFollow();
      return;
    }
    const SpeechRec = window.SpeechRecognition || window.webkitSpeechRecognition;
    if (!SpeechRec) {
      showToast('当前浏览器版本不支持网页语音识别，请使用匀速滚动或原生 App 版', 3600);
      return;
    }
    prepareVoiceIndex();
    pausePlayback();

    const rec = new SpeechRec();
    rec.lang = 'zh-CN';
    rec.continuous = true;
    rec.interimResults = true;

    rec.onstart = () => {
      isVoiceListening = true;
      $('btnVoiceFollow').classList.add('active');
      $('voiceBanner').style.display = 'flex';
      $('voiceBannerText').textContent = '🎙 语音跟随已开启，请自然朗读台词...';
      renderPiPFrame(true);
    };

    rec.onresult = (event) => {
      let latest = '';
      for (let i = event.resultIndex; i < event.results.length; i++) {
        latest += event.results[i][0].transcript;
      }
      if (latest.trim()) {
        $('voiceBannerText').textContent = `🎙 识别到：「${latest.trim().slice(-16)}」`;
        const matched = matchSpokenTranscript(latest);
        if (matched !== null) {
          progress = matched;
          updateScrollPositions();
          renderPiPFrame(true);
        }
      }
    };

    rec.onerror = (e) => {
      if (e.error === 'not-allowed') {
        showToast('未获得麦克风/语音识别权限');
        stopVoiceFollow();
      }
    };

    rec.onend = () => {
      if (isVoiceListening) {
        try { rec.start(); } catch (_) { stopVoiceFollow(); }
      }
    };

    speechRecognition = rec;
    try {
      rec.start();
    } catch (_) {
      showToast('语音识别启动失败，请重试');
      stopVoiceFollow();
    }
  }

  function stopVoiceFollow() {
    isVoiceListening = false;
    $('btnVoiceFollow').classList.remove('active');
    $('voiceBanner').style.display = 'none';
    if (speechRecognition) {
      try { speechRecognition.stop(); } catch (_) {}
      speechRecognition = null;
    }
    renderPiPFrame(true);
  }

  // --- Built-in Camera Prompter ---

  async function startCamera() {
    if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {
      showToast('当前环境不支持网页调用摄像头（需 HTTPS 链接）', 3200);
      return;
    }
    stopCamera();
    try {
      camStream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: camFacingMode, width: { ideal: 1920 }, height: { ideal: 1080 } },
        audio: true
      });
      camVideo.srcObject = camStream;
      camVideo.classList.toggle('mirrored', camFacingMode === 'user');
      await camVideo.play();
    } catch (err) {
      showToast('摄像头启动失败：请允许浏览器访问相机与麦克风权限', 3500);
    }
  }

  function stopCamera() {
    if (isRecording) stopCameraRecording();
    if (camStream) {
      camStream.getTracks().forEach((t) => t.stop());
      camStream = null;
    }
    camVideo.srcObject = null;
  }

  function toggleCameraRecording() {
    if (isRecording) {
      stopCameraRecording();
      pausePlayback();
      return;
    }
    if (!camStream) {
      showToast('请先允许摄像头权限');
      return;
    }
    if (typeof MediaRecorder === 'undefined') {
      showToast('当前浏览器不支持网页录制，请使用「画中画」配合系统相机拍摄', 3600);
      return;
    }
    startWithCountdown(() => beginMediaRecording());
  }

  function beginMediaRecording() {
    recordedChunks = [];
    const mimeCandidates = ['video/mp4', 'video/webm;codecs=vp9,opus', 'video/webm'];
    const mimeType = mimeCandidates.find((m) => MediaRecorder.isTypeSupported?.(m)) || '';
    try {
      mediaRecorder = mimeType ? new MediaRecorder(camStream, { mimeType }) : new MediaRecorder(camStream);
    } catch (e) {
      showToast('无法启动视频录制：' + e.message);
      return;
    }

    mediaRecorder.ondataavailable = (ev) => {
      if (ev.data && ev.data.size > 0) recordedChunks.push(ev.data);
    };

    mediaRecorder.onstop = () => {
      const type = mediaRecorder.mimeType || 'video/mp4';
      const ext = type.includes('webm') ? 'webm' : 'mp4';
      const blob = new Blob(recordedChunks, { type });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `LuminaPrompter_${Date.now()}.${ext}`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 5000);
      showToast('录制完成！已触发视频下载保存', 3200);
    };

    mediaRecorder.start(500);
    isRecording = true;
    recStartMs = Date.now();
    $('btnCamRecord').classList.add('recording');
    $('camRecBadge').classList.add('visible');
    $('camRecTimer').textContent = '00:00';
    clearInterval(recTimerId);
    recTimerId = setInterval(() => {
      const sec = Math.floor((Date.now() - recStartMs) / 1000);
      const m = String(Math.floor(sec / 60)).padStart(2, '0');
      const s = String(sec % 60).padStart(2, '0');
      $('camRecTimer').textContent = `${m}:${s}`;
    }, 300);
  }

  function stopCameraRecording() {
    isRecording = false;
    $('btnCamRecord').classList.remove('recording');
    $('camRecBadge').classList.remove('visible');
    clearInterval(recTimerId);
    if (mediaRecorder && mediaRecorder.state !== 'inactive') {
      try { mediaRecorder.stop(); } catch (_) {}
    }
  }

  // --- Touch Scrubbing & Overlay Resize ---

  function bindVerticalScrub(element, onTap) {
    let isDragging = false;
    let startY = 0;
    let startProgress = 0;
    let moved = false;

    element.addEventListener('pointerdown', (e) => {
      if (e.target.closest('button, input, select, .stage-hud-top, .stage-hud-bottom, .pip-preview-bar')) return;
      isDragging = true;
      startY = e.clientY;
      startProgress = progress;
      moved = false;
      element.setPointerCapture?.(e.pointerId);
    });

    element.addEventListener('pointermove', (e) => {
      if (!isDragging) return;
      const dy = e.clientY - startY;
      if (Math.abs(dy) > 6) moved = true;
      if (!moved) return;
      const span = Math.max(240, stageTextLayer.scrollHeight || 600);
      progress = Math.min(Math.max(startProgress - dy / span, 0), 1);
      syncVoiceCursorFromProgress();
      updateScrollPositions();
      renderPiPFrame(true);
    });

    element.addEventListener('pointerup', (e) => {
      if (isDragging && !moved && !e.target.closest('button, input, select, .stage-hud-top, .stage-hud-bottom, .pip-preview-bar')) {
        onTap();
      }
      isDragging = false;
      moved = false;
    });

    element.addEventListener('pointercancel', () => {
      isDragging = false;
      moved = false;
    });
  }

  function bindCameraOverlayResize() {
    const handle = $('camResizeHandle');
    let startY = 0;
    let startVh = settings.cameraOverlayHeightVh;

    handle.addEventListener('pointerdown', (e) => {
      startY = e.clientY;
      startVh = settings.cameraOverlayHeightVh;
      handle.setPointerCapture?.(e.pointerId);
    });

    handle.addEventListener('pointermove', (e) => {
      if (!startY) return;
      const deltaVh = ((e.clientY - startY) / window.innerHeight) * 100;
      settings.cameraOverlayHeightVh = Math.min(56, Math.max(20, Math.round(startVh + deltaVh)));
      camOverlayBox.style.height = `${settings.cameraOverlayHeightVh}vh`;
      updateScrollPositions();
    });

    handle.addEventListener('pointerup', () => {
      startY = 0;
      saveSettings();
    });
  }

  // --- Settings UI Sync ---

  function syncSettingsUI() {
    $('quickSpeedSlider').value = String(settings.scrollSpeed);
    $('speedBadge').textContent = `${(settings.scrollSpeed / 52).toFixed(1)}x`;
    $('quickPiPAspect').value = settings.pipAspect;
    $('btnMirrorQuick').classList.toggle('primary', settings.isMirroredHorizontally);

    $('setPiPAspect').value = settings.pipAspect;
    $('setPiPFontScale').value = String(Math.round(settings.pipFontScale * 100));
    $('valPiPFontScale').textContent = `${Math.round(settings.pipFontScale * 100)}%`;
    $('setKeepAliveAudio').checked = !!settings.keepAliveAudio;
    $('setShowMiniVideo').checked = !!settings.showMiniVideo;
    pipPreviewBar.classList.toggle('minimized', !settings.showMiniVideo);

    $('setTheme').value = settings.theme;
    $('setFontSize').value = String(settings.fontSize);
    $('valFontSize').textContent = `${settings.fontSize} px`;
    $('setLineHeight').value = String(Math.round(settings.lineHeight * 100));
    $('valLineHeight').textContent = settings.lineHeight.toFixed(2);
    $('setGuidePos').value = String(Math.round(settings.readingGuidePosition * 100));
    $('valGuidePos').textContent = `${Math.round(settings.readingGuidePosition * 100)}%`;
    $('setShowGuide').checked = !!settings.showReadingGuide;
    $('setCountdown').value = String(settings.countdownSeconds);
    $('setMirrorH').checked = !!settings.isMirroredHorizontally;
    $('setMirrorV').checked = !!settings.isMirroredVertically;
    $('camOpacitySlider').value = String(Math.round(settings.backgroundOpacity * 100));
  }

  // --- Event Bindings ---

  function bindEvents() {
    // Pre-warm PiP video stream on first user interaction for instant iOS Safari PiP activation
    window.addEventListener('pointerdown', prewarmPiPVideo, { once: true, passive: true });

    // Tabs
    document.querySelectorAll('.tab-btn').forEach((btn) => {
      btn.addEventListener('click', () => switchTab(btn.dataset.tab));
    });

    // Hero & Script Toolbar
    $('btnHeroLaunchPiP').addEventListener('click', () => {
      switchTab('prompter');
      togglePiP(true);
    });
    $('btnHeroGoStage').addEventListener('click', () => switchTab('prompter'));
    $('btnNewScript').addEventListener('click', () => openEditorModal(null));
    $('btnImportClipboard').addEventListener('click', async () => {
      try {
        const text = (await navigator.clipboard.readText()).trim();
        if (!text) {
          showToast('剪贴板为空');
          return;
        }
        const firstLine = text.split(/\r?\n/).find((l) => l.trim()) || '剪贴板导入';
        const id = 's_' + Date.now();
        scripts.unshift({
          id,
          title: firstLine.trim().slice(0, 22),
          content: text,
          category: '通用文稿',
          isPinned: false,
          updatedAt: Date.now()
        });
        saveScripts();
        renderCategoryChips();
        setActiveScript(id, true);
        showToast('已从剪贴板导入文稿');
      } catch (_) {
        openEditorModal(null);
        showToast('请在新文稿框中长按粘贴内容');
      }
    });

    $('btnImportFile').addEventListener('click', () => $('fileInput').click());
    $('fileInput').addEventListener('change', async (e) => {
      const file = e.target.files?.[0];
      if (!file) return;
      const text = (await file.text()).trim();
      if (!text) {
        showToast('文件内容为空');
        return;
      }
      const id = 's_' + Date.now();
      scripts.unshift({
        id,
        title: file.name.replace(/\.[^.]+$/, '') || '导入文稿',
        content: text,
        category: '通用文稿',
        isPinned: false,
        updatedAt: Date.now()
      });
      saveScripts();
      renderCategoryChips();
      setActiveScript(id, true);
      e.target.value = '';
      showToast(`已导入：${file.name}`);
    });

    $('searchInput').addEventListener('input', (e) => {
      searchQuery = e.target.value;
      renderScriptList();
    });

    // Editor Modal
    $('btnCloseEditor').addEventListener('click', closeEditorModal);
    $('editContent').addEventListener('input', updateEditorStats);
    $('btnEditorPaste').addEventListener('click', async () => {
      try {
        const t = await navigator.clipboard.readText();
        if (t) {
          $('editContent').value = $('editContent').value ? $('editContent').value + '\n\n' + t : t;
          updateEditorStats();
        }
      } catch (_) {
        showToast('请长按输入框直接粘贴');
      }
    });
    $('btnEditorFormat').addEventListener('click', () => {
      const raw = $('editContent').value
        .replace(/\r\n/g, '\n')
        .replace(/。/g, '。\n\n')
        .replace(/！/g, '！\n\n')
        .replace(/？/g, '？\n\n');
      const lines = raw.split('\n').map((l) => l.trim()).filter(Boolean);
      $('editContent').value = lines.join('\n\n');
      updateEditorStats();
      showToast('已完成口播分段排版');
    });
    $('btnSaveOnly').addEventListener('click', () => saveEditorScript(false));
    $('btnSaveAndLaunch').addEventListener('click', () => saveEditorScript(true));

    // Stage Controls
    stageScriptSelect.addEventListener('change', (e) => {
      setActiveScript(e.target.value, true);
    });
    $('btnTogglePiP').addEventListener('click', () => togglePiP(false));
    $('btnStopPiPBanner').addEventListener('click', () => togglePiP(false));
    $('btnOpenQuickSettings').addEventListener('click', () => switchTab('settings'));
    $('btnRevealHud').addEventListener('click', () => stageCanvasWrap.classList.remove('hud-hidden'));

    $('progressSlider').addEventListener('input', (e) => {
      progress = Number(e.target.value) / 1000;
      syncVoiceCursorFromProgress();
      updateScrollPositions();
      renderPiPFrame(true);
    });

    $('btnPlayPause').addEventListener('click', togglePlayPause);
    $('btnResetTop').addEventListener('click', resetToTop);
    $('btnSkipBack').addEventListener('click', () => skipBySeconds(-3));
    $('btnSkipForward').addEventListener('click', () => skipBySeconds(3));
    $('btnVoiceFollow').addEventListener('click', toggleVoiceFollow);
    $('btnStopVoiceBanner').addEventListener('click', stopVoiceFollow);
    $('btnCancelCountdown').addEventListener('click', cancelCountdown);

    $('quickSpeedSlider').addEventListener('input', (e) => {
      settings.scrollSpeed = Number(e.target.value);
      saveSettings();
      syncSettingsUI();
      renderPiPFrame(true);
    });
    $('btnFontMinus').addEventListener('click', () => {
      settings.fontSize = Math.max(18, settings.fontSize - 2);
      saveSettings();
      syncSettingsUI();
      refreshAllTextViews();
    });
    $('btnFontPlus').addEventListener('click', () => {
      settings.fontSize = Math.min(68, settings.fontSize + 2);
      saveSettings();
      syncSettingsUI();
      refreshAllTextViews();
    });
    $('btnMirrorQuick').addEventListener('click', () => {
      settings.isMirroredHorizontally = !settings.isMirroredHorizontally;
      saveSettings();
      syncSettingsUI();
      refreshAllTextViews();
    });
    $('quickPiPAspect').addEventListener('change', (e) => {
      settings.pipAspect = e.target.value;
      saveSettings();
      syncSettingsUI();
      renderPiPFrame(true);
    });

    // Camera Controls
    $('camOpacitySlider').addEventListener('input', (e) => {
      settings.backgroundOpacity = Number(e.target.value) / 100;
      saveSettings();
      refreshAllTextViews();
    });
    $('btnToggleCamOverlay').addEventListener('click', () => {
      camOverlayBox.style.display = 'none';
      $('btnShowCamOverlay').style.display = 'inline-flex';
    });
    $('btnShowCamOverlay').addEventListener('click', () => {
      camOverlayBox.style.display = 'flex';
      $('btnShowCamOverlay').style.display = 'none';
    });
    $('btnCamResetTop').addEventListener('click', resetToTop);
    $('btnCamFlip').addEventListener('click', () => {
      camFacingMode = camFacingMode === 'user' ? 'environment' : 'user';
      startCamera();
    });
    $('btnCamOpenSettings').addEventListener('click', () => switchTab('settings'));
    $('btnCamPlayScript').addEventListener('click', togglePlayPause);
    $('btnCamRecord').addEventListener('click', toggleCameraRecording);
    $('btnCamLaunchPiP').addEventListener('click', () => {
      switchTab('prompter');
      togglePiP(true);
    });

    // Settings Inputs
    $('setPiPAspect').addEventListener('change', (e) => {
      settings.pipAspect = e.target.value;
      saveSettings();
      syncSettingsUI();
      renderPiPFrame(true);
    });
    $('setPiPFontScale').addEventListener('input', (e) => {
      settings.pipFontScale = Number(e.target.value) / 100;
      saveSettings();
      syncSettingsUI();
      invalidatePiPLayout();
      renderPiPFrame(true);
    });
    $('setKeepAliveAudio').addEventListener('change', (e) => {
      settings.keepAliveAudio = e.target.checked;
      saveSettings();
      if (!settings.keepAliveAudio) stopKeepAliveAudio();
    });
    $('setShowMiniVideo').addEventListener('change', (e) => {
      settings.showMiniVideo = e.target.checked;
      saveSettings();
      syncSettingsUI();
      if (settings.showMiniVideo) prewarmPiPVideo();
    });
    $('setTheme').addEventListener('change', (e) => {
      settings.theme = e.target.value;
      saveSettings();
      refreshAllTextViews();
    });
    $('setFontSize').addEventListener('input', (e) => {
      settings.fontSize = Number(e.target.value);
      saveSettings();
      syncSettingsUI();
      refreshAllTextViews();
    });
    $('setLineHeight').addEventListener('input', (e) => {
      settings.lineHeight = Number(e.target.value) / 100;
      saveSettings();
      syncSettingsUI();
      refreshAllTextViews();
    });
    $('setGuidePos').addEventListener('input', (e) => {
      settings.readingGuidePosition = Number(e.target.value) / 100;
      saveSettings();
      syncSettingsUI();
      refreshAllTextViews();
    });
    $('setShowGuide').addEventListener('change', (e) => {
      settings.showReadingGuide = e.target.checked;
      saveSettings();
      refreshAllTextViews();
    });
    $('setCountdown').addEventListener('change', (e) => {
      settings.countdownSeconds = Number(e.target.value);
      saveSettings();
    });
    $('setMirrorH').addEventListener('change', (e) => {
      settings.isMirroredHorizontally = e.target.checked;
      saveSettings();
      syncSettingsUI();
      refreshAllTextViews();
    });
    $('setMirrorV').addEventListener('change', (e) => {
      settings.isMirroredVertically = e.target.checked;
      saveSettings();
      refreshAllTextViews();
    });
    $('btnResetSettings').addEventListener('click', () => {
      if (!confirm('确认恢复全部默认设置？文稿不会被删除。')) return;
      settings = { ...DEFAULT_SETTINGS };
      saveSettings();
      syncSettingsUI();
      refreshAllTextViews();
      showToast('已恢复默认设置');
    });

    // Touch gestures
    bindVerticalScrub(stageCanvasWrap, () => {
      stageCanvasWrap.classList.toggle('hud-hidden');
    });
    bindVerticalScrub(camOverlayCanvas, togglePlayPause);
    bindCameraOverlayResize();

    // Bluetooth Keyboard Shortcuts
    window.addEventListener('keydown', (e) => {
      if (['INPUT', 'TEXTAREA', 'SELECT'].includes(document.activeElement?.tagName)) return;
      if (e.code === 'Space' || e.code === 'Enter') {
        e.preventDefault();
        togglePlayPause();
      } else if (e.code === 'ArrowUp') {
        e.preventDefault();
        settings.scrollSpeed = Math.min(180, settings.scrollSpeed + 8);
        saveSettings();
        syncSettingsUI();
      } else if (e.code === 'ArrowDown') {
        e.preventDefault();
        settings.scrollSpeed = Math.max(16, settings.scrollSpeed - 8);
        saveSettings();
        syncSettingsUI();
      } else if (e.code === 'ArrowLeft' || e.code === 'PageUp') {
        e.preventDefault();
        skipBySeconds(-3);
      } else if (e.code === 'ArrowRight' || e.code === 'PageDown') {
        e.preventDefault();
        skipBySeconds(3);
      } else if (e.key === 'r' || e.key === 'R') {
        resetToTop();
      } else if (e.key === 'p' || e.key === 'P') {
        togglePiP(false);
      }
    });

    // Visibility handling
    document.addEventListener('visibilitychange', () => {
      if (document.hidden && isPiPActive && settings.keepAliveAudio) {
        startKeepAliveAudio();
      } else if (!document.hidden) {
        updateScrollPositions();
        if (isPlaying || isPiPActive) requestWakeLock();
      }
    });

    window.addEventListener('resize', () => updateScrollPositions());
  }

  // --- Boot ---
  function init() {
    renderCategoryChips();
    renderScriptList();
    syncSettingsUI();
    prepareVoiceIndex();
    refreshAllTextViews();
    bindEvents();
    startBackgroundWorkerTicker();
    requestAnimationFrame(rafLoop);

    if ('serviceWorker' in navigator) {
      navigator.serviceWorker.register('./sw.js').catch(() => {});
    }
  }

  init();
})();
