(function () {
  'use strict';

  var root = document.documentElement;
  var THEME_KEY = 'pc-env-station-theme';
  var MISSING = '未检测到';
  var state = {
    token: '',
    envelope: null,
    scanId: null,
    manual: false,
    manualSummary: '',
    manualParallel: '',
    scanning: false,
    byeSent: false,
    dialogFormat: null
  };

  var $ = function (id) { return document.getElementById(id); };
  var toastEl = $('toast');
  var toastTimer = null;
  var progressTimer = null;

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = String(text);
    return node;
  }

  function say(msg) {
    toastEl.textContent = msg;
    toastEl.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { toastEl.classList.remove('show'); }, 3200);
  }

  // ---------- 主题（唯一允许写入 localStorage 的键） ----------
  function setTheme(next) {
    root.setAttribute('data-theme', next);
    $('themeBtn').textContent = next === 'dark' ? '☀ 切换浅色' : '☾ 切换深色';
    try { localStorage.setItem(THEME_KEY, next); } catch (e) {}
  }
  var savedTheme = null;
  try { savedTheme = localStorage.getItem(THEME_KEY); } catch (e) {}
  setTheme(savedTheme === 'dark' || savedTheme === 'light' ? savedTheme : 'light');
  $('themeBtn').addEventListener('click', function () {
    setTheme(root.getAttribute('data-theme') === 'dark' ? 'light' : 'dark');
  });

  // ---------- token（只从注入的注释读取，绝不显示或落盘） ----------
  function readToken() {
    var comments = document.createTreeWalker(document, NodeFilter.SHOW_COMMENT);
    var c;
    while ((c = comments.nextNode())) {
      var v = (c.nodeValue || '').trim();
      if (v && v !== 'LOCAL_TOKEN' && /^[A-Za-z0-9+/=_-]{16,}$/.test(v)) return v;
    }
    var texts = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    var t;
    while ((t = texts.nextNode())) {
      var s = (t.nodeValue || '').trim();
      if (s && /^[A-Za-z0-9+/=_-]{16,}$/.test(s)) return s;
    }
    return '';
  }
  state.token = readToken();

  function postJSON(path, body, keepalive) {
    var payload = Object.assign({ token: state.token }, body || {});
    return fetch(path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
      credentials: 'same-origin',
      cache: 'no-store',
      keepalive: !!keepalive
    }).then(function (res) {
      return res.text().then(function (txt) {
        var parsed = null;
        if (txt) {
          try { parsed = JSON.parse(txt); } catch (e) {}
        }
        return { ok: res.ok, status: res.status, data: parsed };
      });
    });
  }

  function sendBye() {
    if (state.byeSent || location.protocol === 'file:') return;
    state.byeSent = true;
    try {
      fetch('/api/bye', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ token: state.token }),
        credentials: 'same-origin',
        keepalive: true
      }).catch(function () {});
    } catch (e) {}
  }
  window.addEventListener('pagehide', sendBye);

  // ---------- 通用展示工具：缺失、复制、告警 ----------
  function isMissing(v) {
    return v === null || v === undefined || v === '';
  }
  function fmtNum(v, digits) {
    if (isMissing(v)) return MISSING;
    var n = Number(v);
    if (!isFinite(n)) return String(v);
    return digits === undefined ? String(n) : n.toFixed(digits);
  }
  function missingPill() {
    return el('span', 'missing-pill', MISSING);
  }
  function virtualPill() {
    return el('span', 'virtual-pill', '虚拟');
  }
  function copyButton(text) {
    var btn = el('button', 'field-copy', '复制');
    btn.type = 'button';
    btn.title = '复制此字段值（纯本地）';
    btn.addEventListener('click', function () {
      if (!navigator.clipboard || !navigator.clipboard.writeText) {
        say('当前浏览器不支持本地剪贴板复制');
        return;
      }
      navigator.clipboard.writeText(String(text)).then(function () {
        say('已复制到本地剪贴板');
      }).catch(function () {
        say('复制失败，请检查浏览器剪贴板权限');
      });
    });
    return btn;
  }
  function copyableCell(text) {
    var td = el('td');
    if (isMissing(text)) {
      td.className = 'missing';
      td.appendChild(missingPill());
    } else {
      td.appendChild(el('code', null, String(text)));
      td.appendChild(copyButton(text));
    }
    return td;
  }

  function warningMap(data) {
    var map = {};
    var warnings = (data && data.warnings) || [];
    warnings.forEach(function (w) {
      var f = w.field || '';
      var cur = map[f];
      if (!cur || (cur.level !== 'red' && w.level === 'red')) map[f] = w;
    });
    return map;
  }
  function pickWarning(wmap, keys) {
    for (var i = 0; i < keys.length; i++) {
      if (wmap[keys[i]]) return wmap[keys[i]];
    }
    return null;
  }

  function fieldCard(label, value, opts) {
    opts = opts || {};
    var card = el('div', 'field');
    if (opts.span) card.classList.add('span-' + opts.span);
    var warn = opts.warning;
    if (warn) card.classList.add(warn.level === 'red' ? 'alert-field' : 'warn-field');
    if (isMissing(value)) card.classList.add('missing');

    var k = el('div', 'k');
    k.appendChild(el('span', null, label));
    if (!isMissing(opts.copyText !== undefined ? opts.copyText : value)) {
      k.appendChild(copyButton(opts.copyText !== undefined ? opts.copyText : value));
    }
    card.appendChild(k);

    var v = el('div', 'v');
    if (isMissing(value)) {
      v.appendChild(el('span', null, MISSING));
      v.appendChild(missingPill());
    } else {
      v.appendChild(document.createTextNode(String(value)));
      if (opts.pill) v.appendChild(opts.pill);
    }
    card.appendChild(v);

    function addSub(text, muted) {
      if (isMissing(text)) return;
      card.appendChild(el('div', 'sub' + (muted ? ' muted' : ''), text));
    }
    if (warn && warn.message) addSub(warn.message);
    if (opts.subs) {
      opts.subs.forEach(function (s) {
        if (typeof s === 'string') addSub(s, false);
        else addSub(s.text, s.muted);
      });
    }
    if (opts.meter !== undefined && opts.meter !== null && !isMissing(opts.meter)) {
      var m = el('div', 'meter');
      var bar = el('i', warn && warn.level === 'red' ? 'danger' : (warn ? 'warn' : ''));
      bar.style.width = Math.max(0, Math.min(100, Number(opts.meter) || 0)) + '%';
      m.appendChild(bar);
      card.appendChild(m);
    }
    if (opts.after) opts.after(card);
    return card;
  }

  function clear(node) {
    while (node.firstChild) node.removeChild(node.firstChild);
  }
  function appendMissingRow(tbody, colspan, label) {
    var tr = el('tr');
    var td = el('td', 'missing', label || MISSING);
    td.colSpan = colspan;
    tr.appendChild(td);
    tbody.appendChild(tr);
  }
  function formatUptime(minutes) {
    if (isMissing(minutes)) return MISSING;
    var m = Math.max(0, Math.floor(Number(minutes)));
    var d = Math.floor(m / 1440);
    var h = Math.floor((m % 1440) / 60);
    var mm = m % 60;
    return d + ' 天 ' + h + ' 小时 ' + mm + ' 分';
  }

  // ---------- 六大分区渲染 ----------
  function renderHardware(data, wmap) {
    var box = $('sec-hardware');
    clear(box);
    var hw = data.hardware || {};
    var cpu = hw.cpu || {};
    var mem = hw.memory || {};
    var memWarn = pickWarning(wmap, ['hardware.memory.availableGB']);
    var memTotalWarn = pickWarning(wmap, ['hardware.memory.totalGB']);

    box.appendChild(fieldCard('CPU 型号', cpu.model));
    box.appendChild(fieldCard('CPU 核心数', isMissing(cpu.cores) ? null : cpu.cores + ' 核', { copyText: cpu.cores }));
    box.appendChild(fieldCard('CPU 线程数', isMissing(cpu.threads) ? null : cpu.threads + ' 线程', { copyText: cpu.threads }));
    box.appendChild(fieldCard('内存总量', isMissing(mem.totalGB) ? null : fmtNum(mem.totalGB, 2) + ' GB', {
      copyText: mem.totalGB, warning: memTotalWarn
    }));
    box.appendChild(fieldCard('内存可用量', isMissing(mem.availableGB) ? null : fmtNum(mem.availableGB, 2) + ' GB', {
      copyText: mem.availableGB,
      warning: memWarn,
      subs: isMissing(mem.availablePercent) ? null : ['可用率 ' + fmtNum(mem.availablePercent, 1) + '%'],
      meter: isMissing(mem.availablePercent) ? null : 100 - Number(mem.availablePercent)
    }));

    var gpus = hw.gpus || [];
    if (!gpus.length) {
      box.appendChild(fieldCard('显卡型号 / 显存', null, { span: 2 }));
    } else {
      gpus.forEach(function (g) {
        var isVirtual = g && g.isVirtual === true;
        var noteLines = [];
        if (isMissing(g.adapterRAMGB)) {
          noteLines.push('显存 ' + MISSING);
        } else {
          noteLines.push('显存 约 ' + fmtNum(g.adapterRAMGB, 2) + ' GB');
        }
        noteLines.push({ text: 'WMI 口径，仅供参考', muted: true });
        if (g && g.note) noteLines.push({ text: g.note, muted: true });
        box.appendChild(fieldCard(isVirtual ? '虚拟显示适配器' : '显卡型号 / 显存', isMissing(g.name) ? null : g.name, {
          pill: isVirtual ? virtualPill() : null,
          subs: noteLines,
          span: 2
        }));
      });
    }

    var displays = hw.displays || [];
    if (!displays.length) {
      box.appendChild(fieldCard('显示器分辨率 / 缩放', null, { span: 2 }));
    } else {
      displays.forEach(function (d) {
        var subLines = [];
        if (d && d.name) subLines.push(String(d.name));
        subLines.push(d && d.isPrimary ? '主屏' : '副屏');
        var val = isMissing(d.resolution) ? null : String(d.resolution);
        var scalePart = isMissing(d.scalingPercent) ? MISSING : fmtNum(d.scalingPercent, 0) + '%';
        box.appendChild(fieldCard('显示器分辨率 / 缩放', val ? val + ' · 缩放 ' + scalePart : null, {
          copyText: val ? val + ' · 缩放 ' + scalePart : null,
          subs: subLines,
          span: 2
        }));
      });
    }

    var diskCard = fieldCard('硬盘各分区容量与剩余空间', null, { span: 3 });
    var table = el('table');
    var thead = el('thead');
    var hr = el('tr');
    ['分区', '总容量', '剩余空间', '使用率', '状态'].forEach(function (t) { hr.appendChild(el('th', null, t)); });
    thead.appendChild(hr);
    table.appendChild(thead);
    var tbody = el('tbody');
    var disks = hw.disks || [];
    if (!disks.length) {
      var tr = el('tr');
      var td = el('td', 'missing', MISSING);
      td.colSpan = 5;
      tr.appendChild(td);
      tbody.appendChild(tr);
    } else {
      disks.forEach(function (d, i) {
        var dw = pickWarning(wmap, ['hardware.disks[' + i + '].freeGB']);
        var row = el('tr');
        if (dw && dw.level === 'red') row.className = 'row-alert';
        var driveTd = el('td', dw ? 'alert-cell' : null, isMissing(d.drive) ? MISSING : String(d.drive));
        if (isMissing(d.drive)) driveTd.className = 'missing';
        row.appendChild(driveTd);
        row.appendChild(copyableCell(isMissing(d.totalGB) ? null : fmtNum(d.totalGB, 2) + ' GB'));
        row.appendChild(copyableCell(isMissing(d.freeGB) ? null : fmtNum(d.freeGB, 2) + ' GB'));
        row.appendChild(copyableCell(isMissing(d.usedPercent) ? null : fmtNum(d.usedPercent, 1) + '%'));
        var st = el('td', dw ? 'alert-cell' : null);
        if (dw) st.appendChild(el('span', null, (dw.level === 'red' ? '异常：' : '注意：') + dw.message));
        else st.appendChild(el('span', 'missing-pill', '正常'));
        row.appendChild(st);
        tbody.appendChild(row);
      });
    }
    table.appendChild(tbody);
    diskCard.appendChild(table);
    box.appendChild(diskCard);
  }

  function renderSystem(data, wmap) {
    var box = $('sec-system');
    clear(box);
    var sys = data.system || {};
    var os = sys.os || {};
    var cpuWarn = pickWarning(wmap, ['system.cpuUsagePercent']);
    var memWarn = pickWarning(wmap, ['hardware.memory.availableGB']);
    var uptimeWarn = pickWarning(wmap, ['system.uptimeMinutes']);

    box.appendChild(fieldCard('操作系统版本', os.name, { span: 1, subs: isMissing(os.build) ? null : ['内部版本 ' + os.build] }));
    box.appendChild(fieldCard('系统架构', sys.architecture));
    box.appendChild(fieldCard('开机时长', formatUptime(sys.uptimeMinutes), {
      copyText: sys.uptimeMinutes, warning: uptimeWarn
    }));
    box.appendChild(fieldCard('当前 CPU 占用率', isMissing(sys.cpuUsagePercent) ? null : fmtNum(sys.cpuUsagePercent, 1) + '%', {
      copyText: sys.cpuUsagePercent,
      warning: cpuWarn,
      subs: isMissing(data.ui && data.ui.sampleTime) ? null : ['采样时刻 ' + data.ui.sampleTime],
      meter: sys.cpuUsagePercent
    }));
    box.appendChild(fieldCard('当前内存占用率', isMissing(sys.memoryUsagePercent) ? null : fmtNum(sys.memoryUsagePercent, 1) + '%', {
      copyText: sys.memoryUsagePercent,
      warning: memWarn,
      subs: ['与 CPU 占用率同一采样时刻；对应硬件区内存可用量'],
      meter: sys.memoryUsagePercent
    }));
  }

  function renderToolTable(tbody, items, wmap) {
    clear(tbody);
    if (!items || !items.length) {
      appendMissingRow(tbody, 3, MISSING);
      return;
    }
    items.forEach(function (item) {
      var key = item && item.name ? 'devtools[' + item.name + ']' : '';
      var warn = key ? wmap[key] : null;
      var tr = el('tr');
      if (warn) tr.className = 'yellow-row';
      var nameTd = el('td', warn ? 'warn-cell' : null, item.name || MISSING);
      tr.appendChild(nameTd);
      tr.appendChild(copyableCell(item.version));
      tr.appendChild(copyableCell(item.path));
      tbody.appendChild(tr);
    });
  }

  function renderBrowsers(data) {
    var box = $('sec-browsers');
    clear(box);
    var items = data.browsers || [];
    if (!items.length) {
      box.appendChild(fieldCard('已安装浏览器', null, { span: 3 }));
      return;
    }
    items.forEach(function (b) {
      var isChrome = /chrome/i.test(b.name || '');
      box.appendChild(fieldCard(isChrome ? (b.name || 'Google Chrome') + '（主）' : (b.name || MISSING), b.version, {
        span: 1,
        subs: [{ text: b.path || MISSING }]
      }));
    });
  }

  function renderNetwork(data, wmap) {
    var box = $('sec-network');
    clear(box);
    var net = data.network || {};
    var proxyText = net.proxyEnabled === true ? '已启用' : (net.proxyEnabled === false ? '未启用' : null);
    var hostsWarn = pickWarning(wmap, ['network.hostsRuleCount']);
    box.appendChild(fieldCard('是否走代理', proxyText, {
      subs: ['仅报状态，不导出代理地址或账号；未启用为中性状态']
    }));
    box.appendChild(fieldCard('代理端口', net.proxyPort, { copyText: net.proxyPort }));
    box.appendChild(fieldCard('hosts 生效规则', isMissing(net.hostsRuleCount) ? null : net.hostsRuleCount + ' 条', {
      copyText: net.hostsRuleCount,
      warning: hostsWarn,
      subs: ['只报条数与风险摘要，不逐条导出域名']
    }));
    var names = net.envVarNames || [];
    box.appendChild(fieldCard('代理相关环境变量名', names.length ? names.join('、') : null, {
      span: 3,
      subs: ['只列变量名，不含变量值']
    }));

    var tbody = $('tbl-ports');
    clear(tbody);
    var ports = net.listeningPorts || [];
    if (!ports.length) {
      appendMissingRow(tbody, 2, MISSING);
    } else {
      ports.forEach(function (p) {
        var tr = el('tr');
        var tdPort = el('td');
        if (isMissing(p.port)) tdPort.appendChild(missingPill());
        else tdPort.appendChild(el('code', null, String(p.port)));
        tr.appendChild(tdPort);
        tr.appendChild(copyableCell(p.processName));
        tbody.appendChild(tr);
      });
    }
  }

  function renderAITools(data) {
    var agentsBody = $('tbl-agents');
    clear(agentsBody);
    var agents = (data.aiTools && data.aiTools.agents) || [];
    if (!agents.length) {
      appendMissingRow(agentsBody, 3, MISSING);
    } else {
      agents.forEach(function (a) {
        var tr = el('tr');
        tr.appendChild(el('td', null, a.name || MISSING));
        var st = el('td', a.detected === true ? null : 'missing');
        if (a.detected === true) st.textContent = '已检测到';
        else st.appendChild(missingPill());
        tr.appendChild(st);
        tr.appendChild(el('td', null, '仅存在性检查，不执行命令、不读取内容'));
        agentsBody.appendChild(tr);
      });
    }

    var dirsBox = $('sec-ai-dirs');
    clear(dirsBox);
    function dirCard(label, paths) {
      var list = (paths || []).filter(function (p) { return !isMissing(p); });
      var card = fieldCard(label, list.length ? list.length + ' 个目录' : null, {
        subs: ['只报目录位置，不遍历目录内文件、不读取任何内容']
      });
      if (list.length) {
        list.forEach(function (p) {
          var line = el('div', 'sub');
          line.appendChild(el('code', null, p));
          card.appendChild(line);
        });
      }
      return card;
    }
    dirsBox.appendChild(dirCard('配置目录位置', data.aiTools && data.aiTools.configDirs));
    dirsBox.appendChild(dirCard('Skill 目录位置', data.aiTools && data.aiTools.skillDirs));
  }

  function renderAlerts(data) {
    var warnings = data.warnings || [];
    var box = $('alerts');
    var list = $('alertList');
    clear(list);
    if (!warnings.length) {
      box.hidden = true;
      return;
    }
    box.hidden = false;
    warnings.forEach(function (w) {
      var red = w.level === 'red';
      var row = el('div', 'alert' + (red ? '' : ' yellow'));
      row.appendChild(el('span', 'badge', (w.code || '提醒') + (red ? ' · 异常' : ' · 注意')));
      var body = el('div');
      body.appendChild(el('b', null, red ? '异常：' : '注意：'));
      body.appendChild(el('span', null, w.message || MISSING));
      row.appendChild(body);
      list.appendChild(row);
    });
  }

  function renderLimits(data) {
    var limits = data.limits || {};
    var summary = isMissing(limits.summary) ? null : String(limits.summary);
    var parallel = isMissing(limits.parallelAdvice) ? null : String(limits.parallelAdvice);
    var summaryEl = $('limitSummary');
    var parallelEl = $('limitParallel');
    var editBtn = $('editLimitsBtn');
    var resetBtn = $('resetLimitsBtn');
    var sourceA = $('limitsSource');
    var sourceB = $('limitsSource2');

    if (!state.manual) {
      state.manualSummary = summary || '';
      state.manualParallel = parallel || '';
    }
    summaryEl.value = (state.manual ? state.manualSummary : summary) || MISSING;
    parallelEl.value = (state.manual ? state.manualParallel : parallel) || MISSING;
    summaryEl.readOnly = true;
    parallelEl.readOnly = true;
    editBtn.disabled = !summary && !parallel;
    resetBtn.disabled = !state.manual;
    [sourceA, sourceB].forEach(function (p) {
      p.textContent = state.manual ? '手动调整' : '自动推导';
      p.classList.toggle('manual', state.manual);
    });
  }

  function renderTargets(ui) {
    var list = $('targetList');
    clear(list);
    var targets = (ui && ui.exportTargets) || [];
    if (!targets.length) {
      list.appendChild(el('li', null, '目标路径尚未获取'));
      return;
    }
    targets.forEach(function (t) {
      var li = el('li');
      li.appendChild(el('code', null, (t.format === 'md' ? 'pc-profile.md' : 'pc-profile.json') + ' → ' + t.path));
      li.appendChild(el('span', t.exists ? 'exists-tag' : 'fresh-tag', t.exists ? '已存在（覆盖前需确认）' : '尚未生成'));
      list.appendChild(li);
    });
  }

  function renderEnvelope(env) {
    var data = env.data || {};
    var ui = env.ui || {};
    state.envelope = env;
    state.scanId = env.scanId || null;
    var wmap = warningMap(data);

    $('metaStrip').hidden = false;
    $('pendingHint').hidden = true;
    $('metaDetectedAt').textContent = (data.meta && data.meta.detectedAt) ? String(data.meta.detectedAt).replace('T', ' ').slice(0, 16) : MISSING;
    $('metaSampleTime').textContent = ui.sampleTime || MISSING;
    $('metaElapsed').textContent = isMissing(ui.elapsedMs) ? MISSING : (Number(ui.elapsedMs) / 1000).toFixed(1) + ' s';
    $('metaMethod').textContent = (data.meta && data.meta.method) || MISSING;

    var degradedEl = $('degraded');
    if (ui.degraded) {
      degradedEl.hidden = false;
      $('degradedTitle').textContent = '本次检测部分步骤已降级，未完成字段显示「未检测到」';
      var steps = ui.degradedSteps || [];
      $('degradedSteps').textContent = steps.length ? '（' + steps.join('；') + '）' : '';
    } else {
      degradedEl.hidden = true;
    }

    $('exportInfo').hidden = false;
    renderTargets(ui);
    renderAlerts(data);
    renderHardware(data, wmap);
    renderSystem(data, wmap);
    renderToolTable($('tbl-devtools'), data.devtools, wmap);
    renderToolTable($('tbl-pkg'), data.packageManagers, {});
    renderBrowsers(data);
    renderNetwork(data, wmap);
    renderAITools(data);
    renderLimits(data);

    $('exportMdBtn').disabled = !state.scanId;
    $('exportJsonBtn').disabled = !state.scanId;
    $('lastScanNote').textContent = '最近检测：' + $('metaDetectedAt').textContent +
      ' · 采集耗时 ' + $('metaElapsed').textContent +
      (ui.degraded ? ' · 部分降级' : ' · 完成');
  }

  function showDegradedMessage(title, detail) {
    var degradedEl = $('degraded');
    degradedEl.hidden = false;
    $('degradedTitle').textContent = title;
    $('degradedSteps').textContent = detail ? '（' + detail + '）' : '';
    $('lastScanNote').textContent = title;
  }

  function clearResults() {
    state.envelope = null;
    state.scanId = null;
    state.manual = false;
    $('metaStrip').hidden = true;
    $('pendingHint').hidden = false;
    $('exportInfo').hidden = true;
    $('alerts').hidden = true;
    ['sec-hardware', 'sec-system', 'sec-browsers', 'sec-network', 'sec-ai-dirs'].forEach(function (id) {
      clear($(id));
    });
    ['tbl-devtools', 'tbl-pkg', 'tbl-ports', 'tbl-agents'].forEach(function (id) {
      clear($(id));
    });
    renderLimits({});
    $('exportMdBtn').disabled = true;
    $('exportJsonBtn').disabled = true;
  }

  // ---------- 进度与耗时（仅本地计时，不轮询后端） ----------
  function startProgress() {
    var begin = performance.now();
    $('progress').hidden = false;
    $('progressText').textContent = '正在执行本机只读检测…（串行采集，请勿关闭页面）';
    var bar = $('progress').querySelector('.progress-bar > i');
    function tick() {
      var sec = (performance.now() - begin) / 1000;
      $('progressElapsed').textContent = '已用时 ' + sec.toFixed(1) + ' s';
      bar.style.width = Math.min(90, 10 + sec * 3) + '%';
      progressTimer = setTimeout(tick, 200);
    }
    tick();
    return begin;
  }
  function stopProgress(begin) {
    clearTimeout(progressTimer);
    progressTimer = null;
    if (begin !== undefined) {
      var sec = (performance.now() - begin) / 1000;
      $('progressElapsed').textContent = '本次用时 ' + sec.toFixed(1) + ' s';
    }
    $('progress').querySelector('.progress-bar > i').style.width = '100%';
    setTimeout(function () { $('progress').hidden = true; }, 400);
  }

  // ---------- 检测 ----------
  function runScan() {
    if (state.scanning) return;
    if (location.protocol === 'file:') {
      showDegradedMessage('无法连接本机检测服务：请双击 start.bat 启动后访问');
      say('请通过 start.bat 启动本机服务，再打开检测页面');
      return;
    }
    state.scanning = true;
    $('scanBtn').disabled = true;
    $('scanBtn').textContent = '检测中…';
    $('exportMdBtn').disabled = true;
    $('exportJsonBtn').disabled = true;
    var begin = startProgress();
    var controller = typeof AbortController !== 'undefined' ? new AbortController() : null;
    var abortTimer = setTimeout(function () { if (controller) controller.abort(); }, 32000);

    postJSON('/api/scan', {}, false).then(function (res) {
      clearTimeout(abortTimer);
      stopProgress(begin);
      state.scanning = false;
      $('scanBtn').disabled = false;
      $('scanBtn').textContent = '▶ 重新检测';
      if (!res.ok || !res.data || !res.data.scanId || !res.data.data) {
        var errMsg = (res.data && res.data.error) ? res.data.error : ('HTTP ' + res.status);
        clearResults();
        showDegradedMessage('本次检测未成功：' + errMsg + '，未生成任何结果，请重试');
        say('检测失败：' + errMsg);
        return;
      }
      state.manual = false;
      renderEnvelope(res.data);
      if ((performance.now() - begin) > 30000) {
        showDegradedMessage('本次检测超过 30 秒红线，请重试或检查本机负载', '已展示服务端返回的部分结果');
      }
      say('检测完成');
    }).catch(function (err) {
      clearTimeout(abortTimer);
      stopProgress(begin);
      state.scanning = false;
      $('scanBtn').disabled = false;
      $('scanBtn').textContent = '▶ 开始检测';
      var msg = (err && err.name === 'AbortError')
        ? '检测超时（超过 30 秒红线），本机服务未及时返回，请重试'
        : '无法连接本机检测服务，请确认 start.bat 仍在运行，或刷新页面后重试';
      clearResults();
      showDegradedMessage(msg, '未展示任何推测数据');
      say(msg);
    });
  }
  $('scanBtn').addEventListener('click', runScan);

  // ---------- 导出与覆盖确认 ----------
  function getTarget(format) {
    var targets = (state.envelope && state.envelope.ui && state.envelope.ui.exportTargets) || [];
    for (var i = 0; i < targets.length; i++) {
      if (targets[i].format === format) return targets[i];
    }
    return null;
  }
  function openExportDialog(format) {
    if (!state.scanId) {
      say('请先完成检测，再导出档案');
      return;
    }
    var target = getTarget(format);
    state.dialogFormat = format;
    var dlg = $('overwriteDialog');
    $('dialogTitle').textContent = target && target.exists
      ? '目标文件已存在，是否覆盖？'
      : '确认导出 ' + (format === 'md' ? 'pc-profile.md' : 'pc-profile.json');
    $('dialogDesc').textContent = target
      ? '本次将写入：' + target.path + (target.exists ? '（该文件已存在，默认取消；确认后才会覆盖）' : '（新文件）')
      : '导出目标路径未从服务端获取，已取消导出。';
    var list = $('dialogTargets');
    clear(list);
    var targets = (state.envelope && state.envelope.ui && state.envelope.ui.exportTargets) || [];
    targets.forEach(function (t) {
      var li = el('li');
      li.appendChild(el('code', null, (t.format === 'md' ? 'pc-profile.md' : 'pc-profile.json') + ' → ' + t.path));
      li.appendChild(el('span', t.exists ? 'exists-tag' : 'fresh-tag', t.exists ? '已存在' : '尚未生成'));
      list.appendChild(li);
    });
    $('dialogConfirm').textContent = target && target.exists ? '确认覆盖' : '确认导出';
    $('dialogConfirm').disabled = !target;
    dlg.hidden = false;
    $('dialogCancel').focus();
  }
  function closeExportDialog() {
    $('overwriteDialog').hidden = true;
    state.dialogFormat = null;
  }
  $('exportMdBtn').addEventListener('click', function () { openExportDialog('md'); });
  $('exportJsonBtn').addEventListener('click', function () { openExportDialog('json'); });
  $('dialogCancel').addEventListener('click', closeExportDialog);
  $('overwriteDialog').addEventListener('click', function (e) {
    if (e.target === $('overwriteDialog')) closeExportDialog();
  });
  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape' && !$('overwriteDialog').hidden) closeExportDialog();
  });

  function doExport(format) {
    var target = getTarget(format);
    if (!target || !state.scanId) return;
    var body = {
      scanId: state.scanId,
      format: format,
      confirmOverwrite: target.exists === true
    };
    if (state.manual) {
      body.manualLimits = {
        summary: state.manualSummary,
        parallelAdvice: state.manualParallel
      };
    }
    $('dialogConfirm').disabled = true;
    postJSON('/api/export', body, false).then(function (res) {
      closeExportDialog();
      $('dialogConfirm').disabled = false;
      if (res.status === 409) {
        target.exists = true;
        renderTargets(state.envelope.ui);
        showDegradedMessage('目标文件已存在，服务端拒绝覆盖；请确认后重试', target.path);
        say('目标文件已存在，未写入文件');
        return;
      }
      if (!res.ok || !res.data) {
        var msg = (res.data && res.data.error) ? res.data.error : ('HTTP ' + res.status);
        say('导出失败：' + msg);
        return;
      }
      if (res.data.data) {
        state.envelope.data = res.data.data;
        renderAlerts(res.data.data);
        renderLimits(res.data.data);
      }
      target.exists = true;
      renderTargets(state.envelope.ui);
      var written = res.data.written || [];
      var desc = written.map(function (w) { return w.path + '（' + w.bytes + ' 字节）'; }).join('；');
      say('已导出：' + (desc || target.path));
    }).catch(function () {
      closeExportDialog();
      $('dialogConfirm').disabled = false;
      say('无法连接本机服务，导出未完成；请确认 start.bat 仍在运行');
    });
  }
  $('dialogConfirm').addEventListener('click', function () {
    if (state.dialogFormat) doExport(state.dialogFormat);
  });

  // ---------- 性能上限手动微调 ----------
  $('editLimitsBtn').addEventListener('click', function () {
    var summaryEl = $('limitSummary');
    var parallelEl = $('limitParallel');
    if (summaryEl.readOnly) {
      summaryEl.readOnly = false;
      parallelEl.readOnly = false;
      $('editLimitsBtn').textContent = '保存微调';
      $('resetLimitsBtn').disabled = true;
      summaryEl.focus();
    } else {
      var s = summaryEl.value.trim();
      var p = parallelEl.value.trim();
      if (!s || !p) {
        say('两项内容都不能为空，请填写后再保存');
        return;
      }
      state.manual = true;
      state.manualSummary = s;
      state.manualParallel = p;
      summaryEl.value = s;
      parallelEl.value = p;
      summaryEl.readOnly = true;
      parallelEl.readOnly = true;
      $('editLimitsBtn').textContent = '手动微调';
      $('resetLimitsBtn').disabled = false;
      ['limitsSource', 'limitsSource2'].forEach(function (id) {
        $(id).textContent = '手动调整';
        $(id).classList.add('manual');
      });
      say('已保存微调，导出时将随请求传给服务端');
    }
  });
  $('resetLimitsBtn').addEventListener('click', function () {
    state.manual = false;
    renderLimits((state.envelope && state.envelope.data) || {});
    say('已恢复自动推导');
  });

  // ---------- 整段文本复制（纯本地剪贴板） ----------
  function buildPlainText() {
    var lines = ['本机环境检测站 · 本机实测'];
    if (state.envelope && state.envelope.data) {
      var d = state.envelope.data;
      lines.push('检测时间：' + $('metaDetectedAt').textContent);
      lines.push('采样时刻：' + $('metaSampleTime').textContent);
    }
    document.querySelectorAll('details.section').forEach(function (sec) {
      var title = sec.querySelector('.section-head h2');
      if (title) lines.push('', title.textContent.trim());
      sec.querySelectorAll('.field').forEach(function (f) {
        var k = f.querySelector('.k > span');
        var v = f.querySelector('.v');
        if (k && v) lines.push((k.textContent || '').trim() + '：' + (v.textContent || '').trim());
        f.querySelectorAll('.sub').forEach(function (s) {
          var t = (s.textContent || '').trim();
          if (t) lines.push('  ' + t);
        });
      });
      sec.querySelectorAll('table').forEach(function (t) {
        t.querySelectorAll('tr').forEach(function (r) {
          var cells = [];
          r.querySelectorAll('th, td').forEach(function (c) { cells.push((c.textContent || '').trim()); });
          if (cells.length) lines.push(cells.join(' | '));
        });
      });
    });
    lines.push('', '这台机器的性能上限：' + $('limitSummary').value);
    lines.push('并行任务建议：' + $('limitParallel').value);
    return lines.join('\r\n');
  }
  $('copyAllBtn').addEventListener('click', function () {
    if (!navigator.clipboard || !navigator.clipboard.writeText) {
      say('当前浏览器不支持本地剪贴板复制');
      return;
    }
    navigator.clipboard.writeText(buildPlainText()).then(function () {
      say('已复制当前页面文本到本地剪贴板');
    }).catch(function () {
      say('复制失败，请检查浏览器剪贴板权限');
    });
  });

  // ---------- 初始状态 ----------
  renderLimits({});
  if (location.protocol === 'file:') {
    showDegradedMessage('当前以本地文件方式打开，无法连接本机检测服务', '请双击 start.bat 启动后访问自动打开的页面');
  } else if (!state.token) {
    showDegradedMessage('未获取到本机服务令牌，请通过 start.bat 重新打开页面', '页面不会发起无令牌请求');
  }
})();
