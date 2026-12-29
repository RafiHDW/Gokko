// The app's side of the plugin runtime for the browser tests: what
// `plugin_frames.dart` and `plugin_frame_documents.dart` do, in JS. It makes
// each frame's document, has the harness's package server serve it once, and
// takes a frame's messages only when they are signed with that frame's key.
//
// `corpus/plugin_documents.json` holds documents both builders must produce
// (plugin_documents.spec.js here, plugin_frame_documents_test.dart there).
//
// A test starts the runtime with `pluginApp.setup(payload)`; what the frames
// ask for ends up in `window.__calls` with the plugin it was traced to, and
// `pluginApp.answer` says what the app answers.
(function () {
  'use strict';
  var LOOPBACK_SOURCES = ' http://localhost:* http://127.0.0.1:* http://[::1]:*' +
    ' ws://localhost:* ws://127.0.0.1:* ws://[::1]:*';

  function jsonForScript(value) {
    return JSON.stringify(value)
      .replace(/</g, '\\u003c')
      .replace(/\u2028/g, '\\u2028')
      .replace(/\u2029/g, '\\u2029');
  }

  function scriptTag(source) {
    return '<script>' + String(source).replace(/<\/script/gi, '<\\/script') + '<\/script>';
  }

  function localNetwork(plugin) {
    return !!plugin.network && plugin.localNetwork === true;
  }

  function isLoopbackHost(host) {
    if (host === 'localhost' || /\.localhost$/.test(host)) return true;
    var v4 = /^127\.(\d+)\.(\d+)\.(\d+)$/.exec(host);
    return !!v4 && +v4[1] <= 255 && +v4[2] <= 255 && +v4[3] <= 255;
  }

  function isLocalHost(host) {
    if (host === 'localhost' || /\.(localhost|local|lan|home\.arpa|internal)$/.test(host)) return true;
    var v4 = /^(\d+)\.(\d+)\.(\d+)\.(\d+)$/.exec(host);
    if (!v4) return false;
    var a = +v4[1], b = +v4[2];
    return a === 0 || a === 10 || a === 127 || (a === 100 && b >= 64 && b < 128) ||
      (a === 169 && b === 254) || (a === 172 && b >= 16 && b < 32) || (a === 192 && b === 168) || a >= 224;
  }

  function reachable(network, local, pkg) {
    if (network === true && local) return null;
    if (network === true) return ' https: wss:' + LOOPBACK_SOURCES;
    var hosts = pkg ? ' ' + pkg : '';
    if (Array.isArray(network)) {
      network.forEach(function (h) {
        if (!/^(\*\.)?[a-z0-9.-]+$/.test(h)) return;
        var host = h.replace(/^\*\./, '');
        var loopback = isLoopbackHost(host);
        if (!local && !loopback && isLocalHost(host)) return;
        var schemes = local || loopback ? ['https', 'http', 'wss', 'ws'] : ['https', 'wss'];
        schemes.forEach(function (scheme) { hosts += ' ' + scheme + '://' + h + ':*'; });
      });
    }
    return hosts;
  }

  function packageOf(plugin) {
    var pkg = plugin.package;
    if (typeof pkg !== 'string' || !/^http:\/\/127\.0\.0\.1:\d+\/plugins\/[a-z0-9._-]+\/$/.test(pkg)) return null;
    return pkg.slice(pkg.indexOf('/plugins/') + 9, -1) === plugin.pluginId ? pkg : null;
  }

  function policyFor(plugin) {
    var hosts = reachable(plugin.network, localNetwork(plugin), packageOf(plugin));
    if (hosts === null) return null;
    var outside = ' data: blob:' + hosts;
    var shown = outside + (Array.isArray(plugin.mediaOrigins) ? plugin.mediaOrigins : []).filter(function (o) {
      return typeof o === 'string' && /^https?:\/\/(127\.0\.0\.1|localhost):\d+$/.test(o);
    }).map(function (o) { return ' ' + o; }).join('');
    return "default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'" + outside +
      "; style-src 'unsafe-inline'" + outside + '; img-src' + shown + '; media-src' + shown +
      '; font-src' + outside + '; worker-src' + outside + '; frame-src' + outside +
      '; connect-src ' + (hosts ? hosts.slice(1) : "'none'");
  }

  function bootFor(payload, plugin, kind, given, extra) {
    return Object.assign({
      pluginId: plugin.pluginId,
      kind: kind,
      config: plugin.config || {},
      i18n: plugin.i18n || null,
      channel: given.channel,
      vars: plugin.vars || { chat: {}, global: {} },
      storage: plugin.storage || {},
      storageQuota: plugin.storageQuota || 0,
      methods: plugin.methods || [],
      events: plugin.events || [],
      insets: given.insets,
      compat: plugin.compat || null,
      network: plugin.network === true || Array.isArray(plugin.network) ? plugin.network : false,
      localNetwork: localNetwork(plugin),
      package: packageOf(plugin),
      rtcToken: plugin.network === true ? payload.rtcToken || null : null,
      frame: given.frame,
      key: given.key,
      relay: given.relay,
    }, extra || {});
  }

  function headScripts(payload, plugin, boot) {
    var policy = policyFor(plugin);
    var html = (policy ? '<meta http-equiv="Content-Security-Policy" content="' + policy + '">' : '') +
      '<meta charset="utf-8">' +
      '<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">' +
      '<style>html,body{background:transparent!important;margin:0}</style>' +
      '<script>window.__pluginBoot=' + jsonForScript(boot) + ';<\/script>' +
      scriptTag(payload.sdk || '');
    var compat = plugin.compat && (payload.compat || {})[plugin.compat];
    if (compat) html += scriptTag(compat);
    return html;
  }

  function runScriptsDoc(payload, plugin, boot, sources) {
    var run = '(function(){document.currentScript.remove();' + sources.map(function (s) {
      return 'var s=document.createElement("script");s.textContent=' + jsonForScript(s.source +
        '\n//# sourceURL=plugin://' + plugin.pluginId + '/' + s.name) +
        ';document.head.appendChild(s);';
    }).join('') + '})();';
    return '<!doctype html><html><head>' + headScripts(payload, plugin, boot) +
      '</head><body><script>' + run + '<\/script></body></html>';
  }

  function panelDoc(payload, plugin, boot, html) {
    var head = headScripts(payload, plugin, boot);
    html = String(html || '');
    if (!/<(html|head)(\s[^>]*)?>/i.test(html)) {
      return '<!doctype html><html><head>' + head + '</head><body>' + html + '</body></html>';
    }
    var doctype = /^\s*<!doctype[^>]*>/i.exec(html);
    var at = doctype ? doctype[0].length : 0;
    return html.slice(0, at) + head + html.slice(at);
  }

  function chatPanels(plugin) {
    return (plugin.panels || []).filter(function (p) { return p.placement === 'chat'; });
  }

  function isOnePage(plugin) {
    return plugin.onePage === true && chatPanels(plugin).length > 0;
  }

  // The document of a frame of [kind] and the package path it is served at.
  function documentFor(payload, plugin, kind, given, ask) {
    ask = ask || {};
    if (kind === 'main') {
      return { path: plugin.mainPath || 'main.js', doc: runScriptsDoc(payload, plugin,
        bootFor(payload, plugin, kind, given), [{ name: 'main.js', source: plugin.main }]) };
    }
    if (kind === 'file') {
      return { path: ask.scripts[0].name, doc: runScriptsDoc(payload, plugin,
        bootFor(payload, plugin, kind, given), ask.scripts) };
    }
    if (kind === 'panel' && isOnePage(plugin)) {
      var chat = chatPanels(plugin);
      var html = plugin.main
        ? scriptTag(plugin.main + '\n//# sourceURL=plugin://' + plugin.pluginId + '/' + (plugin.mainPath || 'main.js'))
        : '';
      html += chat.map(function (p) { return String(p.html || ''); }).join('');
      return { path: chat[0].src, doc: panelDoc(payload, plugin,
        bootFor(payload, plugin, kind, given, { panelId: chat[0].id, main: true }), html) };
    }
    var panel = (plugin.panels || []).filter(function (p) {
      return p.id === ask.panelId && p.placement === (kind === 'panel' ? 'chat' : 'message');
    })[0];
    if (!panel) return null;
    var extra = { panelId: panel.id };
    if (kind === 'message') extra.messageId = ask.messageId;
    return { path: panel.src, doc: panelDoc(payload, plugin,
      bootFor(payload, plugin, kind, given, extra), panel.html) };
  }

  /* ---------- Frames ---------- */
  var payload = null;
  var frames = new Map();
  var fileScripts = {};
  var made = 0;
  var REFUSED = { ok: false, error: { code: 'permission_denied', message: 'Not a running plugin frame' } };

  function hex(bytes) {
    return Array.prototype.map.call(bytes, function (b) { return (b + 256).toString(16).slice(1); }).join('');
  }

  function record(name, request) { window.__calls.push({ name: name, request: request }); }

  function pluginOf(id) {
    return ((payload && payload.plugins) || []).filter(function (p) { return p.pluginId === id; })[0];
  }

  async function open(m) {
    var plugin = pluginOf(m.pluginId);
    if (!plugin) return REFUSED;
    var frame = 'f' + (++made), key = crypto.getRandomValues(new Uint8Array(32));
    var built = documentFor(payload, plugin, m.kind, {
      channel: m.channel, insets: m.insets, frame: frame, key: hex(key), relay: payload.layer !== undefined,
    }, { panelId: m.panelId, messageId: m.messageId, scripts: fileScripts[m.handlerId] });
    if (!built) return REFUSED;
    frames.set(frame, { pluginId: m.pluginId, messageId: m.messageId, seen: new Set(),
      key: await crypto.subtle.importKey('raw', key, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']) });
    var res = await fetch('http://127.0.0.1:4177/__frames', {
      method: 'POST', body: JSON.stringify({ pluginId: m.pluginId, path: built.path || 'index.html', doc: built.doc }),
    });
    var url = await res.text();
    (window.__frameUrls = window.__frameUrls || []).push(url);
    return { ok: true, result: { frame: frame, url: url } };
  }

  async function signed(m) {
    var frame = frames.get(m.frame);
    if (!frame || typeof m.body !== 'string') return null;
    var mac = hex(new Uint8Array(await crypto.subtle.sign('HMAC', frame.key,
      new TextEncoder().encode(m.seq + '\n' + m.body))));
    if (mac !== m.mac || frame.seen.has(m.seq) || !frames.has(m.frame)) return null;
    frame.seen.add(m.seq);
    return { frame: frame, body: JSON.parse(m.body) };
  }

  async function bridge(m) {
    m = m || {};
    if (m.op === 'open') return open(m);
    if (m.op === 'close' || m.op === 'gone') {
      var gone = frames.get(m.frame);
      frames.delete(m.frame);
      if (gone && m.op === 'gone' && pluginOf(gone.pluginId).network !== true) {
        record('pluginNetwork', { pluginId: gone.pluginId, host: 'navigation', blocked: true });
      }
      return { ok: true, result: null };
    }
    var from = await signed(m);
    if (!from) { record('refused', { frame: m.frame, claims: m.pluginId }); return REFUSED; }
    var body = from.body, pluginId = from.frame.pluginId;
    if (body.kind === 'call') {
      var request = { pluginId: pluginId, messageId: from.frame.messageId, method: body.method, params: body.params };
      record('pluginBridge', request);
      return window.pluginApp.answer(request);
    }
    var name = { emit: 'pluginEmit', net: 'pluginNetwork', req: 'pluginHttp' }[body.kind];
    delete body.kind;
    record(name, Object.assign({ pluginId: pluginId }, body));
    return { ok: true, result: null };
  }

  // What the page gets of [full]: nothing it need not know.
  function pageSetup(full) {
    return {
      layer: full.layer,
      owner: full.owner,
      dock: full.dock,
      dockLook: full.dockLook,
      plugins: (full.plugins || []).map(function (p) {
        return {
          pluginId: p.pluginId,
          name: p.name,
          dock: p.dock,
          policy: policyFor(p),
          onePage: isOnePage(p),
          hasMain: typeof p.main === 'string' && p.main !== '',
          events: p.events || [],
          messageActions: p.messageActions || [],
          panels: (p.panels || []).map(function (panel) {
            var out = Object.assign({}, panel);
            delete out.html;
            return out;
          }),
        };
      }),
    };
  }

  window.__calls = window.__calls || [];
  // On a page of the app itself, where a test puts this in before anything
  // else, the whole Flutter side is stubbed here; the harness page has more.
  window.flutter_inappwebview = window.flutter_inappwebview || {
    callHandler: async function (name, arg) {
      if (name === 'pluginBridge') return bridge(arg);
      record(name, arg || {});
      return { ok: true, result: null };
    },
  };
  window.pluginApp = {
    documentFor: documentFor,
    policyFor: policyFor,
    bridge: bridge,
    answer: async function () { return { ok: true, result: null }; },
    setup: function (full) {
      frames.clear();
      full = Object.assign({}, full, { plugins: (full.plugins || []).map(function (p) {
        return Object.assign({}, p, { package: p.package || 'http://127.0.0.1:4177/plugins/' + p.pluginId + '/' });
      }) });
      payload = full;
      return window.glazePlugins.setup(pageSetup(full));
    },
    // Starts the plugins in [list] (again) next to the running ones.
    addPlugins: function (list) {
      list = list.map(function (p) {
        return Object.assign({}, p, { package: p.package || 'http://127.0.0.1:4177/plugins/' + p.pluginId + '/' });
      });
      var ids = list.map(function (p) { return p.pluginId; });
      frames.forEach(function (f, id) { if (ids.indexOf(f.pluginId) >= 0) frames.delete(id); });
      var all = payload.plugins.slice();
      list.forEach(function (p) {
        var at = all.findIndex(function (x) { return x.pluginId === p.pluginId; });
        if (at < 0) all.push(p); else all[at] = p;
      });
      payload = Object.assign({}, payload, { plugins: all });
      window.glazePlugins.addPlugins(Object.assign(pageSetup(Object.assign({}, payload, { plugins: list })), {
        order: all.map(function (p) { return p.pluginId; }),
      }));
    },
    // [scripts]: the handler's own, when it has any.
    runFileHandler: function (pluginId, handlerId, file, scripts) {
      fileScripts[handlerId] = scripts;
      return window.glazePlugins.runFileHandler(pluginId, handlerId, file, !!(scripts && scripts.length));
    },
  };
})();
