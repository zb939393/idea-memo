// 拾光备忘录 · 本地服务
// 作用：1) 托管页面  2) 把灵感数据落盘到 data/memos.json，供系统级提醒读取
// 零依赖，仅用 Node 内置模块。启动：node server.js
'use strict';

const http = require('http');
const fs = require('fs');
const path = require('path');
const { execFile } = require('child_process');

const ROOT = __dirname;
const DATA_DIR = path.join(ROOT, 'data');
const DATA_FILE = path.join(DATA_DIR, 'memos.json');
const SHOT_DIR = path.join(DATA_DIR, 'screenshots');
const TRASH_DIR = path.join(DATA_DIR, 'trash');
const TRASH_META = path.join(TRASH_DIR, 'meta.json');
const PORT = Number(process.env.MEMO_PORT || 8765);
const POWERSHELL = process.env.MEMO_POWERSHELL || 'powershell.exe';
const WINDOWS_SCRIPT = path.join(ROOT, 'list-windows.ps1');
const CAPTURE_SCRIPT = path.join(ROOT, 'capture-window.ps1');

if (!fs.existsSync(DATA_DIR)) fs.mkdirSync(DATA_DIR, { recursive: true });
if (!fs.existsSync(SHOT_DIR)) fs.mkdirSync(SHOT_DIR, { recursive: true });
if (!fs.existsSync(TRASH_DIR)) fs.mkdirSync(TRASH_DIR, { recursive: true });
if (!fs.existsSync(DATA_FILE)) fs.writeFileSync(DATA_FILE, '[]', 'utf8');

const SHOT_NAME_RE = /^shot-[\d-]+\.png$/;
function readTrashMeta() {
  try {
    const d = JSON.parse(fs.readFileSync(TRASH_META, 'utf8'));
    return Array.isArray(d) ? d : [];
  } catch (e) { return []; }
}
function writeTrashMeta(list) {
  fs.writeFileSync(TRASH_META, JSON.stringify(list, null, 2), 'utf8');
}
function uniqueShotName(dir, name) {
  if (!fs.existsSync(path.join(dir, name))) return name;
  const stamp = Date.now();
  const base = name.replace(/\.png$/, '');
  let n = name;
  for (let i = 0; i < 100; i++) {
    n = base + '-' + stamp + (i ? '-' + i : '') + '.png';
    if (!fs.existsSync(path.join(dir, n))) return n;
  }
  return base + '-' + Math.random().toString(36).slice(2) + '.png';
}

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.ics': 'text/calendar; charset=utf-8',
  '.png': 'image/png', '.jpg': 'image/jpeg', '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon'
};

function send(res, code, body, type) {
  res.writeHead(code, {
    'Content-Type': type || 'text/plain; charset=utf-8',
    'Cache-Control': 'no-store',
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET,POST,OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type'
  });
  res.end(body);
}

function readMemos() {
  try {
    const raw = fs.readFileSync(DATA_FILE, 'utf8');
    const data = JSON.parse(raw);
    return Array.isArray(data) ? data : [];
  } catch (e) { return []; }
}

function writeMemos(list) {
  const tmp = DATA_FILE + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(list, null, 2), 'utf8');
  fs.renameSync(tmp, DATA_FILE);
}

function readBody(req, limit = 6 * 1024 * 1024) {
  return new Promise((resolve, reject) => {
    let body = '';
    req.on('data', chunk => {
      body += chunk;
      if (body.length > limit) { req.destroy(); reject(new Error('请求体过大')); }
    });
    req.on('end', () => {
      try { resolve(JSON.parse(body || '{}')); }
      catch (e) { reject(new Error('请求体不是合法 JSON')); }
    });
    req.on('error', reject);
  });
}

function runScript(script, args) {
  return new Promise((resolve, reject) => {
    execFile(POWERSHELL,
      ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script].concat(args),
      { timeout: 30000, maxBuffer: 4 * 1024 * 1024, windowsHide: true },
      (err, stdout, stderr) => {
        if (err) return reject(new Error(String(stderr || err.message).trim().slice(0, 300)));
        const text = String(stdout || '').replace(/^\uFEFF/, '').trim();
        try { resolve(JSON.parse(text)); }
        catch (e) { reject(new Error('脚本输出解析失败：' + text.slice(0, 200))); }
      });
  });
}

function sendJson(res, code, obj) {
  return send(res, code, JSON.stringify(obj), 'application/json; charset=utf-8');
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://localhost');
  const route = url.pathname;

  if (req.method === 'OPTIONS') return send(res, 204, '');

  if (route === '/api/ping') return send(res, 200, 'pong');

  if (route === '/api/memos' && req.method === 'GET') {
    return send(res, 200, JSON.stringify(readMemos()), 'application/json; charset=utf-8');
  }

  if (route === '/api/memos' && req.method === 'POST') {
    let body = '';
    req.on('data', chunk => {
      body += chunk;
      if (body.length > 5 * 1024 * 1024) req.destroy();
    });
    req.on('end', () => {
      try {
        const data = JSON.parse(body);
        if (!Array.isArray(data)) throw new Error('not array');
        writeMemos(data);
        return send(res, 200, JSON.stringify({ ok: true, count: data.length }), 'application/json; charset=utf-8');
      } catch (e) {
        return send(res, 400, JSON.stringify({ ok: false, error: String(e.message || e) }), 'application/json; charset=utf-8');
      }
    });
    return;
  }

  // 在线窗口列表（供交易备忘录选择截图目标）
  if (route === '/api/windows' && req.method === 'GET') {
    return runScript(WINDOWS_SCRIPT, [])
      .then(windows => sendJson(res, 200, { ok: true, windows: Array.isArray(windows) ? windows : [] }))
      .catch(e => sendJson(res, 500, { ok: false, error: e.message }));
  }

  // 截图：mode = screen（全屏） / hwnd（指定窗口） / title（标题关键字，默认市场概况）
  if (route === '/api/capture' && req.method === 'POST') {
    return readBody(req).then(data => {
      const mode = String(data.mode || 'title');
      let args;
      if (mode === 'screen') {
        args = ['-FullScreen'];
      } else if (mode === 'hwnd') {
        const hwnd = String(data.hwnd || '');
        if (!/^\d+$/.test(hwnd)) throw new Error('hwnd 无效');
        args = ['-Hwnd', hwnd];
      } else {
        args = ['-TitleHint', String(data.titleHint || '市场概况')];
      }
      return runScript(CAPTURE_SCRIPT, args).then(result => {
        if (!result || result.ok !== true) throw new Error((result && result.error) || '截图失败');
        return sendJson(res, 200, result);
      });
    }).catch(e => sendJson(res, 500, { ok: false, error: e.message }));
  }

  // 保存标注后的截图：mode=overwrite 覆盖原文件；mode=copy 另存为新文件（保留原图）
  // 接收 {data:"data:image/png;base64,...", name:"shot-xxx.png", mode:"overwrite"|"copy"}
  if (route === '/api/screenshot/save' && req.method === 'POST') {
    return readBody(req, 64 * 1024 * 1024).then(data => {
      const raw = String((data && data.data) || '');
      const m = /^data:image\/png;base64,(.+)$/s.exec(raw);
      if (!m) throw new Error('仅支持 PNG 图片数据');
      const buf = Buffer.from(m[1], 'base64');
      if (!buf.length || buf.length > 40 * 1024 * 1024) throw new Error('图片数据无效或过大');
      const mode = data.mode === 'overwrite' ? 'overwrite' : 'copy';
      const d = new Date();
      const p = n => String(n).padStart(2, '0');
      const newName = () => 'shot-' + d.getFullYear() + p(d.getMonth() + 1) + p(d.getDate()) + '-' +
        p(d.getHours()) + p(d.getMinutes()) + p(d.getSeconds()) + '-' +
        String(Math.floor(Math.random() * 90000) + 10000) + '.png';
      let name, backup = null;
      if (mode === 'overwrite') {
        name = String(data.name || '');
        if (!/^shot-[\d-]+\.png$/.test(name)) throw new Error('文件名无效');
        const target = path.join(SHOT_DIR, name);
        if (fs.existsSync(target)) {
          const bname = newName();
          fs.copyFileSync(target, path.join(SHOT_DIR, bname));
          backup = { file: bname, url: '/data/screenshots/' + bname };
        }
      } else {
        name = newName();
      }
      fs.writeFileSync(path.join(SHOT_DIR, name), buf);
      return sendJson(res, 200, { ok: true, file: name, url: '/data/screenshots/' + name, backup });
    }).catch(e => sendJson(res, 500, { ok: false, error: e.message }));
  }

  // 删除截图：不直接抹掉，移入 data/trash 垃圾桶并记录来源，可还原
  if (route === '/api/screenshot/delete' && req.method === 'POST') {
    return readBody(req).then(data => {
      const name = String(data.file || '');
      if (!SHOT_NAME_RE.test(name)) throw new Error('文件名无效');
      const target = path.join(SHOT_DIR, name);
      if (fs.existsSync(target)) {
        const trashName = uniqueShotName(TRASH_DIR, name);
        fs.renameSync(target, path.join(TRASH_DIR, trashName));
        const meta = readTrashMeta().filter(x => x.file !== trashName);
        meta.unshift({
          file: trashName,
          original: name,
          deletedAt: new Date().toISOString(),
          memoId: String(data.memoId || ''),
          list: data.list === 'feedback' ? 'feedback' : 'screenshots',
          index: Number.isInteger(data.index) ? data.index : -1,
          source: String(data.source || ''),
          size: fs.statSync(path.join(TRASH_DIR, trashName)).size
        });
        writeTrashMeta(meta);
      }
      return sendJson(res, 200, { ok: true, trashed: true });
    }).catch(e => sendJson(res, 500, { ok: false, error: e.message }));
  }

  // 垃圾桶列表
  if (route === '/api/trash/list' && req.method === 'GET') {
    const meta = readTrashMeta();
    const seen = new Set();
    const items = [];
    for (const e of meta) {
      if (!SHOT_NAME_RE.test(String(e.file || ''))) continue;
      const f = path.join(TRASH_DIR, e.file);
      if (!fs.existsSync(f)) continue;
      seen.add(e.file);
      items.push({ ...e, url: '/data/trash/' + e.file, size: fs.statSync(f).size });
    }
    for (const f of fs.readdirSync(TRASH_DIR)) {
      if (!SHOT_NAME_RE.test(f) || seen.has(f)) continue;
      const st = fs.statSync(path.join(TRASH_DIR, f));
      items.push({ file: f, original: f, deletedAt: st.mtime.toISOString(), memoId: '', list: 'screenshots', source: '', size: st.size, url: '/data/trash/' + f });
    }
    items.sort((a, b) => String(b.deletedAt || '').localeCompare(String(a.deletedAt || '')));
    return sendJson(res, 200, { ok: true, items });
  }

  // 还原截图到 data/screenshots，并返回原归属信息供前端重新挂回备忘录
  if (route === '/api/trash/restore' && req.method === 'POST') {
    return readBody(req).then(data => {
      const file = String(data.file || '');
      if (!SHOT_NAME_RE.test(file)) throw new Error('文件名无效');
      const src = path.join(TRASH_DIR, file);
      if (!fs.existsSync(src)) throw new Error('垃圾桶里找不到这张截图');
      const meta = readTrashMeta();
      const entry = meta.find(x => x.file === file) || { original: file, memoId: '', list: 'screenshots', source: '' };
      const want = SHOT_NAME_RE.test(String(entry.original || '')) ? entry.original : file;
      const destName = uniqueShotName(SHOT_DIR, want);
      fs.renameSync(src, path.join(SHOT_DIR, destName));
      writeTrashMeta(meta.filter(x => x.file !== file));
      return sendJson(res, 200, { ok: true, file: destName, url: '/data/screenshots/' + destName, entry });
    }).catch(e => sendJson(res, 500, { ok: false, error: e.message }));
  }

  // 彻底删除垃圾桶中的单张截图
  if (route === '/api/trash/delete' && req.method === 'POST') {
    return readBody(req).then(data => {
      const file = String(data.file || '');
      if (!SHOT_NAME_RE.test(file)) throw new Error('文件名无效');
      const target = path.join(TRASH_DIR, file);
      if (fs.existsSync(target)) fs.unlinkSync(target);
      writeTrashMeta(readTrashMeta().filter(x => x.file !== file));
      return sendJson(res, 200, { ok: true });
    }).catch(e => sendJson(res, 500, { ok: false, error: e.message }));
  }

  // 清空截图垃圾桶
  if (route === '/api/trash/empty' && req.method === 'POST') {
    for (const f of fs.readdirSync(TRASH_DIR)) {
      if (SHOT_NAME_RE.test(f)) {
        try { fs.unlinkSync(path.join(TRASH_DIR, f)); } catch (e) { /* ignore */ }
      }
    }
    writeTrashMeta([]);
    return sendJson(res, 200, { ok: true });
  }

  // 批量还原截图（导入备份时调用）：{screenshots:{"shot-xxx.png":"data:image/png;base64,..."}}
  // 同名文件已存在则跳过，避免覆盖用户现有数据；文件名白名单校验防止路径穿越
  if (route === '/api/screenshots/restore' && req.method === 'POST') {
    return readBody(req, 64 * 1024 * 1024).then(data => {
      const shots = data && data.screenshots;
      if (!shots || typeof shots !== 'object' || Array.isArray(shots)) throw new Error('截图数据无效');
      let restored = 0, skipped = 0, failed = 0;
      for (const name of Object.keys(shots)) {
        if (!/^shot-[\d-]+\.png$/.test(name)) { failed++; continue; }
        const target = path.join(SHOT_DIR, name);
        if (fs.existsSync(target)) { skipped++; continue; }
        const raw = String(shots[name] || '');
        const m = /^data:image\/(?:png|jpeg);base64,(.+)$/s.exec(raw);
        if (!m) { failed++; continue; }
        try {
          const buf = Buffer.from(m[1], 'base64');
          if (!buf.length) { failed++; continue; }
          fs.writeFileSync(target, buf);
          restored++;
        } catch (e) { failed++; }
      }
      return sendJson(res, 200, { ok: true, restored, skipped, failed });
    }).catch(e => sendJson(res, 500, { ok: false, error: e.message }));
  }

  // 批量读取截图为 base64（导出备份时调用）：{files:["shot-xxx.png",...]}
  if (route === '/api/screenshots/export' && req.method === 'POST') {
    return readBody(req).then(data => {
      const files = data && Array.isArray(data.files) ? data.files : [];
      const out = {};
      for (const name of files) {
        if (!/^shot-[\d-]+\.png$/.test(name)) continue;
        const target = path.join(SHOT_DIR, name);
        if (!fs.existsSync(target)) continue;
        try {
          const buf = fs.readFileSync(target);
          const ext = path.extname(name).toLowerCase();
          const mime = ext === '.jpg' || ext === '.jpeg' ? 'image/jpeg' : 'image/png';
          out[name] = 'data:' + mime + ';base64,' + buf.toString('base64');
        } catch (e) { /* skip unreadable file */ }
      }
      return sendJson(res, 200, { ok: true, screenshots: out });
    }).catch(e => sendJson(res, 500, { ok: false, error: e.message }));
  }

  // 静态文件
  let rel = decodeURIComponent(route);
  if (rel === '/' || rel === '') rel = '/index.html';
  const filePath = path.join(ROOT, path.normalize(rel).replace(/^([/\\])+/, ''));
  if (!filePath.startsWith(ROOT)) return send(res, 403, 'forbidden');

  fs.readFile(filePath, (err, buf) => {
    if (err) return send(res, 404, 'not found');
    const ext = path.extname(filePath).toLowerCase();
    send(res, 200, buf, MIME[ext] || 'application/octet-stream');
  });
});

server.listen(PORT, '127.0.0.1', () => {
  console.log('拾光备忘录服务已启动：http://127.0.0.1:' + PORT);
  console.log('数据文件：' + DATA_FILE);
});
