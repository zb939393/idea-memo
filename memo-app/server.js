// 拾光备忘录 · 本地服务
// 作用：1) 托管页面  2) 把灵感数据落盘到 data/memos.json，供系统级提醒读取
// 零依赖，仅用 Node 内置模块。启动：node server.js
'use strict';

const http = require('http');
const fs = require('fs');
const path = require('path');

const ROOT = __dirname;
const DATA_DIR = path.join(ROOT, 'data');
const DATA_FILE = path.join(DATA_DIR, 'memos.json');
const PORT = Number(process.env.MEMO_PORT || 8765);

if (!fs.existsSync(DATA_DIR)) fs.mkdirSync(DATA_DIR, { recursive: true });
if (!fs.existsSync(DATA_FILE)) fs.writeFileSync(DATA_FILE, '[]', 'utf8');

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
