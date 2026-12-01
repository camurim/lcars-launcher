import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import '../protocol/lcars_protocol.dart';

typedef StateSnapshotProvider = Future<Map<String, dynamic>> Function();
typedef LayoutApplyCallback = Future<void> Function(LcarsLayoutConfig layout);

/// Servidor HTTP local embutido no app mobile para edição confortável
/// de páginas e blocos pelo navegador do PC (Wi-Fi ou USB via `adb forward`).
class WebEditorServer {
  static const int defaultPort = 8787;

  HttpServer? _server;
  String? _sessionPin;
  List<String> _localIps = const [];

  bool get isRunning => _server != null;
  int get port => _server?.port ?? defaultPort;
  String get sessionPin => _sessionPin ?? '';
  List<String> get localIps => _localIps;

  List<String> get accessUrls => [
        for (final ip in _localIps) 'http://$ip:$port/?pin=$sessionPin',
      ];

  String get usbAccessUrl => 'http://127.0.0.1:$port/?pin=$sessionPin';

  Future<void> start({
    required StateSnapshotProvider getState,
    required LayoutApplyCallback onApplyLayout,
    int port = defaultPort,
  }) async {
    if (_server != null) return;
    _sessionPin = (1000 + Random.secure().nextInt(9000)).toString();
    _localIps = await _detectLocalIpv4s();

    final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _server = server;

    unawaited(_serveLoop(server, getState, onApplyLayout));
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _sessionPin = null;
    _localIps = const [];
    if (s != null) {
      await s.close(force: true);
    }
  }

  Future<List<String>> _detectLocalIpv4s() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final ips = <String>[];
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && !ips.contains(addr.address)) {
            ips.add(addr.address);
          }
        }
      }
      return ips;
    } catch (_) {
      return const [];
    }
  }

  bool _isAuthorized(HttpRequest req) {
    final pin = _sessionPin;
    if (pin == null || pin.isEmpty) return false;
    final headerPin = req.headers.value('x-deck-pin');
    final queryPin = req.uri.queryParameters['pin'];
    return headerPin == pin || queryPin == pin;
  }

  Future<void> _serveLoop(
    HttpServer server,
    StateSnapshotProvider getState,
    LayoutApplyCallback onApplyLayout,
  ) async {
    await for (final req in server) {
      try {
        req.response.headers.set('Cache-Control', 'no-store');
        final path = req.uri.path;

        if (req.method == 'GET' && (path == '/' || path == '/index.html')) {
          req.response.headers.contentType = ContentType.html;
          req.response.write(_editorHtml);
          await req.response.close();
          continue;
        }

        if (path.startsWith('/api/')) {
          if (!_isAuthorized(req)) {
            req.response.statusCode = HttpStatus.unauthorized;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({'error': 'Invalid or missing PIN'}));
            await req.response.close();
            continue;
          }

          if (req.method == 'GET' && path == '/api/state') {
            final snapshot = await getState();
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode(snapshot));
            await req.response.close();
            continue;
          }

          if (req.method == 'POST' && path == '/api/layout') {
            final body = await utf8.decoder.bind(req).join();
            final decoded = jsonDecode(body) as Map<String, dynamic>;
            final layout = LcarsLayoutConfig.fromLayoutSyncPayload(decoded);
            await onApplyLayout(layout);
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'status': 'ok',
              'pages': layout.pages.length,
              'blocks': layout.allBlocks.length,
            }));
            await req.response.close();
            continue;
          }
        }

        req.response.statusCode = HttpStatus.notFound;
        req.response.write('Not Found');
        await req.response.close();
      } catch (err) {
        try {
          req.response.statusCode = HttpStatus.internalServerError;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'error': err.toString()}));
          await req.response.close();
        } catch (_) {}
      }
    }
  }
}

const String _editorHtml = r'''<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Sci-Fi Deck Control — Web Editor</title>
  <style>
    :root { color-scheme: dark; --bg:#09090d; --card:#14141c; --border:#2b2b38; --amber:#ff9900; --lav:#cc99cc; --sky:#9999ff; --peach:#ffaa66; --gold:#ffcc66; --red:#cc6666; --txt:#ffe5b4; }
    * { box-sizing: border-box; }
    body { margin:0; font-family: system-ui, -apple-system, sans-serif; background:var(--bg); color:var(--txt); }
    header { display:flex; align-items:center; justify-content:space-between; gap:12px; padding:14px 20px; border-bottom:3px solid var(--amber); background:#000; position:sticky; top:0; z-index:10; }
    .brand { display:flex; align-items:center; gap:12px; }
    .pill { width:44px; height:24px; border-radius:12px 0 0 12px; background:var(--amber); }
    h1 { margin:0; font-size:16px; letter-spacing:2px; color:var(--amber); text-transform:uppercase; }
    .btn { border:0; border-radius:999px; padding:8px 16px; font-weight:700; font-size:12px; letter-spacing:1px; text-transform:uppercase; cursor:pointer; }
    .btn-amber { background:var(--amber); color:#000; }
    .btn-sky { background:var(--sky); color:#000; }
    .btn-red { background:transparent; border:1px solid var(--red); color:var(--red); }
    .btn-ghost { background:#1d1d28; border:1px solid var(--border); color:var(--txt); }
    main { max-width:1180px; margin:0 auto; padding:20px; display:grid; grid-template-columns: 1fr 380px; gap:20px; }
    @media (max-width: 900px) { main { grid-template-columns: 1fr; } }
    .panel { background:var(--card); border:1px solid var(--border); border-radius:16px; padding:16px; }
    .tabs { display:flex; flex-wrap:wrap; gap:8px; margin-bottom:14px; align-items:center; }
    .tab { padding:6px 14px; border-radius:999px; border:1px solid var(--border); background:#1c1c26; color:var(--txt); font-weight:700; font-size:12px; cursor:pointer; text-transform:uppercase; }
    .tab.active { background:var(--amber); color:#000; border-color:var(--amber); }
    .grid { display:grid; grid-template-columns: repeat(auto-fill, minmax(210px, 1fr)); gap:12px; }
    .blk { border-radius:14px; padding:12px; border:2px solid var(--border); background:#0c0c12; display:flex; flex-direction:column; gap:8px; cursor:pointer; }
    .blk.selected { border-color:var(--sky); box-shadow:0 0 0 2px rgba(153,153,255,.35); }
    .blk-top { display:flex; justify-content:space-between; font-size:11px; opacity:.8; text-transform:uppercase; }
    .blk-title { font-weight:800; font-size:15px; letter-spacing:1px; text-transform:uppercase; }
    .blk-actions { display:flex; gap:6px; margin-top:auto; }
    .blk-actions button { padding:4px 8px; font-size:11px; border-radius:8px; border:1px solid var(--border); background:#181822; color:var(--txt); cursor:pointer; }
    label { display:block; font-size:11px; text-transform:uppercase; letter-spacing:1px; color:var(--lav); margin:10px 0 4px; font-weight:700; }
    input, select, textarea { width:100%; padding:8px 10px; border-radius:10px; border:1px solid var(--border); background:#09090d; color:#f4f4f5; font-size:13px; }
    .row2 { display:grid; grid-template-columns:1fr 1fr; gap:8px; }
    .status { font-size:12px; font-weight:700; color:var(--sky); }
    .hidden { display:none !important; }
    .pin-gate { max-width:360px; margin:80px auto; text-align:center; }
  </style>
</head>
<body>
  <header>
    <div class="brand">
      <div class="pill"></div>
      <div>
        <h1>Sci-Fi Deck Control • Web Editor</h1>
        <div id="status-bar" class="status">Connecting...</div>
      </div>
    </div>
    <div style="display:flex; gap:8px;">
      <button id="btn-reload" class="btn btn-ghost">Reload</button>
      <button id="btn-save-all" class="btn btn-amber">Save & Apply to Device</button>
    </div>
  </header>

  <section id="pin-gate" class="panel pin-gate hidden">
    <h2 style="margin-top:0; color:var(--amber);">Session PIN Required</h2>
    <p style="font-size:13px; opacity:.8;">Enter the 4-digit PIN shown in the mobile app's Web Editor dialog.</p>
    <input id="pin-input" maxlength="4" placeholder="1234" style="text-align:center; font-size:22px; letter-spacing:6px;" />
    <button id="btn-unlock" class="btn btn-amber" style="width:100%; margin-top:12px;">Unlock Editor</button>
  </section>

  <main id="editor-main" class="hidden">
    <section class="panel">
      <div class="tabs" id="pages-tabs"></div>
      <div style="display:flex; gap:8px; margin-bottom:14px; flex-wrap:wrap;">
        <button id="btn-add-block" class="btn btn-sky">+ New Block</button>
        <button id="btn-add-page" class="btn btn-ghost">+ New Page</button>
        <button id="btn-rename-page" class="btn btn-ghost">Rename Page</button>
        <button id="btn-delete-page" class="btn btn-red">Delete Page</button>
      </div>
      <div class="grid" id="blocks-grid"></div>
    </section>

    <aside class="panel" id="block-editor">
      <h2 id="editor-title" style="margin:0 0 8px; font-size:14px; color:var(--amber); text-transform:uppercase;">Select or add a block</h2>
      <div id="editor-form" class="hidden">
        <label>Block Type</label>
        <select id="f-kind">
          <option value="pc_action">PC Action (Remote)</option>
          <option value="local_app">Device App (Local)</option>
          <option value="local_ctrl">Device Control (Volume/Brightness/BT)</option>
          <option value="info">Info Panel (PC / Local Sensor)</option>
          <option value="countdown">Countdown Panel (Target Date)</option>
          <option value="http_json">HTTP / REST Panel (JSON)</option>
        </select>

        <div id="sec-pc-action">
          <label>Synced PC Action</label>
          <select id="f-pc-action"></select>
        </div>

        <div id="sec-local-app" class="hidden">
          <label>Installed App on Device</label>
          <select id="f-local-app"></select>
        </div>

        <div id="sec-local-ctrl" class="hidden">
          <label>Device Control</label>
          <select id="f-local-ctrl"></select>
        </div>

        <div id="sec-info" class="hidden">
          <label>Data Source</label>
          <select id="f-info-source">
            <option value="pc_telemetry">PC Telemetry / Shell Commands</option>
            <option value="local_device">Device Local Sensor</option>
          </select>
          <label>Metric</label>
          <select id="f-info-metric"></select>
          <label>Display Style</label>
          <select id="f-display-format">
            <option value="bar">Segmented Bar</option>
            <option value="sparkline">Line Chart (Sparkline)</option>
            <option value="gauge">Radial Gauge</option>
            <option value="value">Numeric Only</option>
          </select>
          <label>Alarm Mode (Red Alert)</label>
          <select id="f-alarm-mode">
            <option value="none">Disabled</option>
            <option value="visual">Visual (Flashing Red)</option>
            <option value="sound">Sound (Klaxon)</option>
            <option value="both">Visual + Sound</option>
          </select>
          <div class="row2">
            <div><label>Min (&le;)</label><input id="f-alarm-min" type="number" step="any" /></div>
            <div><label>Max (&ge;)</label><input id="f-alarm-max" type="number" step="any" /></div>
          </div>
        </div>

        <div id="sec-countdown" class="hidden">
          <div class="row2">
            <div><label>Start Date</label><input id="f-cd-start" type="date" /></div>
            <div><label>Target Date</label><input id="f-cd-target" type="date" /></div>
          </div>
          <label>Display Style</label>
          <select id="f-cd-format">
            <option value="bar">Segmented Bar</option>
            <option value="gauge">Radial Gauge</option>
          </select>
        </div>

        <div id="sec-http" class="hidden">
          <label>REST URL (GET JSON)</label>
          <input id="f-http-url" placeholder="https://..." />
          <label>JSON Path or Template {{...}}</label>
          <input id="f-http-path" placeholder="USDBRL.bid or {{book}} {{chapter}}:{{verse}}" />
          <div class="row2">
            <div><label>Prefix</label><input id="f-http-prefix" /></div>
            <div><label>Suffix</label><input id="f-http-suffix" /></div>
          </div>
          <div class="row2">
            <div><label>Refresh (sec)</label><input id="f-http-refresh" type="number" value="60" min="5" /></div>
            <div>
              <label>Route</label>
              <select id="f-http-proxy">
                <option value="false">Direct (Device)</option>
                <option value="true">Proxy via PC (USB)</option>
              </select>
            </div>
          </div>
        </div>

        <label>Panel Label</label>
        <input id="f-label" />

        <label>Panel Color</label>
        <select id="f-color">
          <option value="amber">Amber (#FF9900)</option>
          <option value="lavender">Lavender (#CC99CC)</option>
          <option value="cyan">Sky Blue (#9999FF)</option>
          <option value="peach">Peach (#FFAA66)</option>
          <option value="gold">Gold (#FFCC66)</option>
          <option value="red_alert">Red Alert (#CC6666)</option>
        </select>

        <div style="display:flex; gap:8px; margin-top:16px;">
          <button id="btn-apply-block" class="btn btn-amber" style="flex:1;">Apply Block</button>
          <button id="btn-remove-block" class="btn btn-red">Delete</button>
        </div>
      </div>
    </aside>
  </main>

  <script>
    const COLOR_MAP = { amber:'#ff9900', lavender:'#cc99cc', cyan:'#9999ff', peach:'#ffaa66', gold:'#ffcc66', red_alert:'#cc6666' };
    let pin = new URLSearchParams(location.search).get('pin') || '';
    let state = null;
    let activePageIdx = 0;
    let selectedBlockIdx = -1;

    const $ = (id) => document.getElementById(id);
    const setStatus = (msg) => { $('status-bar').textContent = msg; };

    async function api(path, opts = {}) {
      const headers = Object.assign({ 'X-Deck-Pin': pin }, opts.headers || {});
      const res = await fetch(path, Object.assign({}, opts, { headers }));
      if (res.status === 401) {
        $('pin-gate').classList.remove('hidden');
        $('editor-main').classList.add('hidden');
        throw new Error('Unauthorized');
      }
      if (!res.ok) throw new Error(await res.text());
      return res.json();
    }

    async function loadState() {
      try {
        setStatus('Loading device layout...');
        state = await api('/api/state');
        $('pin-gate').classList.add('hidden');
        $('editor-main').classList.remove('hidden');
        populateStaticSelects();
        if (activePageIdx >= state.layout.pages.length) activePageIdx = 0;
        selectedBlockIdx = -1;
        renderPages();
        renderBlocks();
        renderEditor();
        setStatus(`Connected • ${state.layout.pages.length} page(s) loaded`);
      } catch (e) {
        setStatus('PIN required or device unreachable');
      }
    }

    function populateStaticSelects() {
      $('f-pc-action').innerHTML = (state.actions || []).map(a => `<option value="${a.id}">${a.name} (${a.category})</option>`).join('');
      $('f-local-app').innerHTML = (state.installed_apps || []).map(a => `<option value="${a.package}">${a.name}</option>`).join('');
      $('f-local-ctrl').innerHTML = Object.entries(state.local_controls || {}).map(([k,v]) => `<option value="${k}">${v}</option>`).join('');
      updateInfoMetrics();
    }

    function updateInfoMetrics() {
      const src = $('f-info-source').value;
      const items = src === 'pc_telemetry'
        ? [
            ['cpu.usage_percent', 'PC: CPU Usage (%)'],
            ['memory.free_gb', 'PC: Free RAM (GB)'],
            ['temperature.cpu_celsius', 'PC: CPU Temp (°C)'],
            ...(state.actions || []).filter(a => a.command_type === 'shell').map(a => [`cmd:${a.id}`, `PC CMD: ${a.name}`])
          ]
        : [
            ['clock', 'Local: Time'],
            ['stardate', 'Local: Stardate'],
            ['battery_level', 'Local: Battery Level']
          ];
      $('f-info-metric').innerHTML = items.map(([k,v]) => `<option value="${k}">${v}</option>`).join('');
    }

    function detectKind(blk) {
      if (blk.block_type === 'action') {
        if ((blk.action_id || '').startsWith('local_app:')) return 'local_app';
        if ((blk.action_id || '').startsWith('local_ctrl:')) return 'local_ctrl';
        return 'pc_action';
      }
      if ((blk.metric_key || '').startsWith('countdown:')) return 'countdown';
      if ((blk.metric_key || '').startsWith('http:')) return 'http_json';
      return 'info';
    }

    function renderPages() {
      const wrap = $('pages-tabs');
      wrap.innerHTML = '';
      state.layout.pages.forEach((p, i) => {
        const b = document.createElement('button');
        b.className = 'tab' + (i === activePageIdx ? ' active' : '');
        b.textContent = p.title;
        b.onclick = () => { activePageIdx = i; selectedBlockIdx = -1; renderPages(); renderBlocks(); renderEditor(); };
        wrap.appendChild(b);
      });
    }

    function renderBlocks() {
      const grid = $('blocks-grid');
      const blocks = state.layout.pages[activePageIdx].blocks;
      grid.innerHTML = '';
      blocks.forEach((blk, idx) => {
        const div = document.createElement('div');
        div.className = 'blk' + (idx === selectedBlockIdx ? ' selected' : '');
        div.style.borderColor = idx === selectedBlockIdx ? 'var(--sky)' : (COLOR_MAP[blk.color_token] || 'var(--amber)');
        const kind = detectKind(blk);
        div.innerHTML = `
          <div class="blk-top"><span>${kind}</span><span>#${idx + 1}</span></div>
          <div class="blk-title" style="color:${COLOR_MAP[blk.color_token] || '#ff9900'}">${blk.label}</div>
          <div class="blk-actions">
            <button data-mv="-1" ${idx === 0 ? 'disabled' : ''}>◄</button>
            <button data-mv="1" ${idx === blocks.length - 1 ? 'disabled' : ''}>►</button>
          </div>`;
        div.onclick = (e) => {
          const mv = e.target.getAttribute('data-mv');
          if (mv) {
            e.stopPropagation();
            const target = idx + Number(mv);
            const [item] = blocks.splice(idx, 1);
            blocks.splice(target, 0, item);
            selectedBlockIdx = target;
            renderBlocks();
            renderEditor();
            return;
          }
          selectedBlockIdx = idx;
          renderBlocks();
          renderEditor();
        };
        grid.appendChild(div);
      });
    }

    function toggleKindSections() {
      const k = $('f-kind').value;
      $('sec-pc-action').classList.toggle('hidden', k !== 'pc_action');
      $('sec-local-app').classList.toggle('hidden', k !== 'local_app');
      $('sec-local-ctrl').classList.toggle('hidden', k !== 'local_ctrl');
      $('sec-info').classList.toggle('hidden', k !== 'info');
      $('sec-countdown').classList.toggle('hidden', k !== 'countdown');
      $('sec-http').classList.toggle('hidden', k !== 'http_json');
    }

    function renderEditor() {
      const form = $('editor-form');
      if (selectedBlockIdx < 0) {
        $('editor-title').textContent = 'Select or add a block';
        form.classList.add('hidden');
        return;
      }
      const blk = state.layout.pages[activePageIdx].blocks[selectedBlockIdx];
      $('editor-title').textContent = `Editing: ${blk.label}`;
      form.classList.remove('hidden');

      const kind = detectKind(blk);
      $('f-kind').value = kind;
      $('f-label').value = blk.label || '';
      $('f-color').value = blk.color_token || 'amber';
      toggleKindSections();

      if (kind === 'pc_action') $('f-pc-action').value = blk.action_id || '';
      if (kind === 'local_app') $('f-local-app').value = (blk.action_id || '').replace('local_app:', '');
      if (kind === 'local_ctrl') $('f-local-ctrl').value = (blk.action_id || '').replace('local_ctrl:', '');
      if (kind === 'info') {
        $('f-info-source').value = blk.source || 'pc_telemetry';
        updateInfoMetrics();
        $('f-info-metric').value = blk.metric_key || 'cpu.usage_percent';
        $('f-display-format').value = blk.display_format || 'bar';
        $('f-alarm-mode').value = blk.alarm_mode || 'none';
        $('f-alarm-min').value = blk.alarm_min ?? '';
        $('f-alarm-max').value = blk.alarm_max ?? '';
      }
      if (kind === 'countdown') {
        try {
          const cd = JSON.parse((blk.metric_key || '').slice(10));
          $('f-cd-start').value = cd.start || '';
          $('f-cd-target').value = cd.target || '';
        } catch {}
        $('f-cd-format').value = blk.display_format === 'gauge' ? 'gauge' : 'bar';
      }
      if (kind === 'http_json') {
        try {
          const hp = JSON.parse((blk.metric_key || '').slice(5));
          $('f-http-url').value = hp.url || '';
          $('f-http-path').value = hp.path || '';
          $('f-http-prefix').value = hp.prefix || '';
          $('f-http-suffix').value = hp.suffix || '';
          $('f-http-refresh').value = hp.refresh_sec || 60;
          $('f-http-proxy').value = String(Boolean(hp.use_pc_proxy));
        } catch {}
      }
    }

    $('f-kind').onchange = toggleKindSections;
    $('f-info-source').onchange = updateInfoMetrics;

    $('btn-apply-block').onclick = () => {
      if (selectedBlockIdx < 0) return;
      const blocks = state.layout.pages[activePageIdx].blocks;
      const old = blocks[selectedBlockIdx];
      const kind = $('f-kind').value;
      const next = {
        id: old.id,
        block_type: (kind === 'pc_action' || kind === 'local_app' || kind === 'local_ctrl') ? 'action' : 'info',
        label: $('f-label').value.trim() || 'PANEL',
        col: selectedBlockIdx % 3,
        row: Math.floor(selectedBlockIdx / 3),
        col_span: 1,
        row_span: 1,
        color_token: $('f-color').value,
      };
      if (kind === 'pc_action') next.action_id = $('f-pc-action').value;
      if (kind === 'local_app') next.action_id = 'local_app:' + $('f-local-app').value;
      if (kind === 'local_ctrl') next.action_id = 'local_ctrl:' + $('f-local-ctrl').value;
      if (kind === 'info') {
        next.source = $('f-info-source').value;
        next.metric_key = $('f-info-metric').value;
        next.display_format = $('f-display-format').value;
        if ($('f-alarm-mode').value !== 'none') {
          next.alarm_mode = $('f-alarm-mode').value;
          if ($('f-alarm-min').value !== '') next.alarm_min = Number($('f-alarm-min').value);
          if ($('f-alarm-max').value !== '') next.alarm_max = Number($('f-alarm-max').value);
        }
      }
      if (kind === 'countdown') {
        const today = new Date().toISOString().slice(0, 10);
        next.source = 'local_device';
        next.metric_key = 'countdown:' + JSON.stringify({
          start: $('f-cd-start').value || today,
          target: $('f-cd-target').value || today
        });
        next.display_format = $('f-cd-format').value;
      }
      if (kind === 'http_json') {
        next.source = 'local_device';
        next.metric_key = 'http:' + JSON.stringify({
          url: $('f-http-url').value.trim(),
          path: $('f-http-path').value.trim(),
          prefix: $('f-http-prefix').value,
          suffix: $('f-http-suffix').value,
          refresh_sec: Number($('f-http-refresh').value) || 60,
          use_pc_proxy: $('f-http-proxy').value === 'true'
        });
      }
      blocks[selectedBlockIdx] = next;
      renderBlocks();
      setStatus('Block updated locally — click "Save & Apply to Device" to sync.');
    };

    $('btn-remove-block').onclick = () => {
      if (selectedBlockIdx < 0) return;
      state.layout.pages[activePageIdx].blocks.splice(selectedBlockIdx, 1);
      selectedBlockIdx = -1;
      renderBlocks();
      renderEditor();
    };

    $('btn-add-block').onclick = () => {
      const blocks = state.layout.pages[activePageIdx].blocks;
      blocks.push({
        id: 'blk_' + Math.random().toString(16).slice(2, 10),
        block_type: 'action',
        label: 'NEW BLOCK',
        col: blocks.length % 3,
        row: Math.floor(blocks.length / 3),
        col_span: 1,
        row_span: 1,
        color_token: 'amber',
        action_id: (state.actions[0] && state.actions[0].id) || ''
      });
      selectedBlockIdx = blocks.length - 1;
      renderBlocks();
      renderEditor();
    };

    $('btn-add-page').onclick = () => {
      const name = prompt('New page name:', `DECK 0${state.layout.pages.length + 1}`);
      if (!name) return;
      state.layout.pages.push({
        id: 'page_' + Math.random().toString(16).slice(2, 10),
        title: name.trim(),
        accent_color: 'lavender',
        blocks: []
      });
      activePageIdx = state.layout.pages.length - 1;
      selectedBlockIdx = -1;
      renderPages(); renderBlocks(); renderEditor();
    };

    $('btn-rename-page').onclick = () => {
      const p = state.layout.pages[activePageIdx];
      const name = prompt('Rename page:', p.title);
      if (!name) return;
      p.title = name.trim();
      renderPages();
    };

    $('btn-delete-page').onclick = () => {
      if (state.layout.pages.length <= 1) return alert('At least one page is required.');
      if (!confirm('Delete current page?')) return;
      state.layout.pages.splice(activePageIdx, 1);
      activePageIdx = Math.max(0, activePageIdx - 1);
      selectedBlockIdx = -1;
      renderPages(); renderBlocks(); renderEditor();
    };

    $('btn-save-all').onclick = async () => {
      try {
        setStatus('Sending layout to device...');
        const res = await api('/api/layout', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(state.layout)
        });
        setStatus(`Applied live on device! (${res.pages} pages, ${res.blocks} blocks)`);
      } catch (e) {
        setStatus('Error saving: ' + e.message);
      }
    };

    $('btn-reload').onclick = loadState;
    $('btn-unlock').onclick = () => { pin = $('pin-input').value.trim(); loadState(); };
    loadState();
  </script>
</body>
</html>''';
