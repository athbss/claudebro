// Claude Bro sync server — zero-dependency Node.js.
//
// A per-user remote filesystem with three verbs (list / read / write), used by
// the app to mirror Claude Code transcripts and project files between machines.
//
// Tenant isolation: every request carries `Authorization: Bearer <token>`; a
// token maps to exactly one directory under DATA_DIR/users/<uid>/ and no
// endpoint can reach outside it. User creation requires ADMIN_TOKEN.
//
// Env: PORT (default 8787), DATA_DIR (default ./data), ADMIN_TOKEN (required
// for user management; the server refuses to start without it).

'use strict';

const http = require('http');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const PORT = Number(process.env.PORT || 8787);
const DATA_DIR = path.resolve(process.env.DATA_DIR || './data');
const ADMIN_TOKEN = process.env.ADMIN_TOKEN;
const MAX_FILE_BYTES = 50 * 1024 * 1024;

if (!ADMIN_TOKEN) {
  console.error('ADMIN_TOKEN is required');
  process.exit(1);
}

const usersFile = path.join(DATA_DIR, 'users.json');
fs.mkdirSync(DATA_DIR, { recursive: true });

function loadUsers() {
  try {
    return JSON.parse(fs.readFileSync(usersFile, 'utf8'));
  } catch {
    return {};
  }
}

function saveUsers(users) {
  fs.writeFileSync(usersFile, JSON.stringify(users, null, 2));
}

// token -> { id, name, createdAt }
let users = loadUsers();

function timingSafeEqual(a, b) {
  const ha = crypto.createHash('sha256').update(String(a)).digest();
  const hb = crypto.createHash('sha256').update(String(b)).digest();
  return crypto.timingSafeEqual(ha, hb);
}

function bearer(req) {
  const header = req.headers.authorization || '';
  return header.startsWith('Bearer ') ? header.slice(7) : null;
}

/// Rejects traversal and absolute paths; returns a safe relative path or null.
function sanitize(rawPath) {
  if (!rawPath || rawPath.includes('\0')) return null;
  const normalized = path.posix.normalize(rawPath);
  if (normalized.startsWith('/') || normalized.startsWith('..')) return null;
  if (normalized.split('/').some((part) => part === '..')) return null;
  return normalized;
}

function userRoot(user) {
  return path.join(DATA_DIR, 'users', user.id);
}

function json(res, status, body) {
  const data = JSON.stringify(body);
  res.writeHead(status, { 'Content-Type': 'application/json' });
  res.end(data);
}

function listRecursive(root, prefix) {
  const start = path.join(root, prefix);
  const results = [];
  const stack = [start];

  while (stack.length) {
    const dir = stack.pop();
    let entries;
    try {
      entries = fs.readdirSync(dir, { withFileTypes: true });
    } catch {
      continue;
    }
    for (const entry of entries) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        stack.push(full);
      } else if (entry.isFile()) {
        const stat = fs.statSync(full);
        results.push({
          path: path.relative(root, full).split(path.sep).join('/'),
          mtime: Math.floor(stat.mtimeMs),
          size: stat.size,
        });
      }
    }
  }
  return results;
}

function readBody(req, limit) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on('data', (chunk) => {
      total += chunk.length;
      if (total > limit) {
        reject(new Error('too large'));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

// --- Public endpoints: landing page, waitlist, feedback ---------------------

const PUBLIC_DIR = path.join(__dirname, 'public');

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
  '.json': 'application/json',
  '.woff2': 'font/woff2',
  '.woff': 'font/woff',
  '.map': 'application/json',
};

/// Resolves a request path to a real file inside PUBLIC_DIR, or null if it
/// escapes the directory or doesn't exist. '/' maps to index.html.
function resolvePublicFile(pathname) {
  const rel = pathname === '/' ? 'index.html' : decodeURIComponent(pathname).replace(/^\/+/, '');
  const full = path.normalize(path.join(PUBLIC_DIR, rel));
  if (full !== PUBLIC_DIR && !full.startsWith(PUBLIC_DIR + path.sep)) return null;
  try {
    if (fs.statSync(full).isFile()) return full;
  } catch {
    // fall through
  }
  return null;
}

// Naive per-IP limiter for the public form endpoints.
const submissions = new Map(); // ip -> { count, windowStart }
function rateLimited(ip) {
  const now = Date.now();
  const entry = submissions.get(ip) || { count: 0, windowStart: now };
  if (now - entry.windowStart > 24 * 3600 * 1000) {
    entry.count = 0;
    entry.windowStart = now;
  }
  entry.count += 1;
  submissions.set(ip, entry);
  return entry.count > 30;
}

async function handlePublic(req, res, url) {
  // Serve any static file from public/ (the built SPA + assets). API routes
  // start with /v1/, so they never collide with static paths.
  if ((req.method === 'GET' || req.method === 'HEAD') && !url.pathname.startsWith('/v1/')) {
    const file = resolvePublicFile(url.pathname);
    if (file) {
      const ext = path.extname(file).toLowerCase();
      const type = MIME[ext] || 'application/octet-stream';
      // Hashed asset files are immutable; HTML must always revalidate.
      const cache = /\/assets\/.+\.[0-9a-f]{8,}\./.test(url.pathname)
        ? 'public, max-age=31536000, immutable'
        : 'public, max-age=300';
      const stat = fs.statSync(file);
      res.writeHead(200, { 'Content-Type': type, 'Cache-Control': cache, 'Content-Length': stat.size });
      if (req.method === 'HEAD') { res.end(); return true; }
      fs.createReadStream(file).pipe(res);
      return true;
    }
  }

  const forms = {
    '/v1/public/waitlist': ['waitlist.jsonl', (b) => typeof b.email === 'string' && b.email.includes('@')],
    '/v1/public/feedback': ['feedback.jsonl', (b) => typeof b.message === 'string' && b.message.trim()],
  };
  const form = forms[url.pathname];
  if (form && req.method === 'POST') {
    const ip = req.headers['x-forwarded-for']?.split(',')[0]?.trim()
      || req.socket.remoteAddress || '?';
    if (rateLimited(ip)) return json(res, 429, { error: 'slow down' }), true;

    let body = {};
    try {
      body = JSON.parse((await readBody(req, 32 * 1024)).toString() || '{}');
    } catch {
      return json(res, 400, { error: 'bad json' }), true;
    }
    const [file, valid] = form;
    if (!valid(body)) return json(res, 400, { error: 'invalid' }), true;

    const record = {
      name: String(body.name || '').slice(0, 120),
      email: String(body.email || '').slice(0, 200),
      type: String(body.type || '').slice(0, 20),
      message: String(body.message || '').slice(0, 4000),
      at: new Date().toISOString(),
    };
    const dir = path.join(DATA_DIR, 'public');
    fs.mkdirSync(dir, { recursive: true });
    fs.appendFileSync(path.join(dir, file), JSON.stringify(record) + '\n');
    return json(res, 200, { ok: true }), true;
  }

  return false;
}

// --- App releases: admin uploads a zip, clients self-update -----------------

const APP_DIR = () => path.join(DATA_DIR, 'app');

async function handleAppRelease(req, res, url) {
  if (url.pathname === '/v1/public/app/latest' && req.method === 'GET') {
    try {
      const latest = JSON.parse(fs.readFileSync(path.join(APP_DIR(), 'latest.json'), 'utf8'));
      return json(res, 200, { version: latest.version, url: '/v1/public/app/download' }), true;
    } catch {
      return json(res, 404, { error: 'no release' }), true;
    }
  }

  if (url.pathname === '/v1/public/app/download' && req.method === 'GET') {
    try {
      const latest = JSON.parse(fs.readFileSync(path.join(APP_DIR(), 'latest.json'), 'utf8'));
      const file = path.join(APP_DIR(), latest.file);
      const stat = fs.statSync(file);
      res.writeHead(200, {
        'Content-Type': 'application/zip',
        'Content-Length': stat.size,
        'Content-Disposition': `attachment; filename="${latest.file}"`,
      });
      fs.createReadStream(file).pipe(res);
    } catch {
      json(res, 404, { error: 'no release' });
    }
    return true;
  }

  if (url.pathname === '/v1/admin/app' && req.method === 'PUT') {
    const token = bearer(req);
    if (!token || !timingSafeEqual(token, ADMIN_TOKEN)) {
      return json(res, 401, { error: 'unauthorized' }), true;
    }
    const version = String(url.searchParams.get('version') || '').slice(0, 40);
    if (!/^\d+\.\d+\.\d+$/.test(version)) return json(res, 400, { error: 'bad version' }), true;

    let body;
    try {
      body = await readBody(req, 200 * 1024 * 1024);
    } catch {
      return json(res, 413, { error: 'too large' }), true;
    }

    fs.mkdirSync(APP_DIR(), { recursive: true });
    const file = `ClaudeBro-${version}.zip`;
    fs.writeFileSync(path.join(APP_DIR(), file), body);
    fs.writeFileSync(path.join(APP_DIR(), 'latest.json'),
      JSON.stringify({ version, file, at: new Date().toISOString() }));
    return json(res, 200, { ok: true, version, size: body.length }), true;
  }

  return false;
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://localhost');

  if (await handlePublic(req, res, url)) return;
  if (await handleAppRelease(req, res, url)) return;

  const token = bearer(req);

  // --- Admin: user management -------------------------------------------
  if (url.pathname === '/v1/users' && req.method === 'POST') {
    if (!token || !timingSafeEqual(token, ADMIN_TOKEN)) {
      return json(res, 401, { error: 'unauthorized' });
    }
    let body = {};
    try {
      body = JSON.parse((await readBody(req, 64 * 1024)).toString() || '{}');
    } catch {
      return json(res, 400, { error: 'bad json' });
    }
    const userToken = crypto.randomBytes(32).toString('hex');
    const user = {
      id: crypto.randomUUID(),
      name: String(body.name || 'user').slice(0, 80),
      createdAt: new Date().toISOString(),
    };
    users[userToken] = user;
    saveUsers(users);
    fs.mkdirSync(userRoot(user), { recursive: true });
    return json(res, 201, { token: userToken, id: user.id, name: user.name });
  }

  // --- Everything else requires a user token ----------------------------
  const user = token && users[token];
  if (!user) return json(res, 401, { error: 'unauthorized' });
  const root = userRoot(user);

  if (url.pathname === '/v1/whoami' && req.method === 'GET') {
    return json(res, 200, { id: user.id, name: user.name });
  }

  if (url.pathname === '/v1/list' && req.method === 'GET') {
    const prefix = sanitize(url.searchParams.get('prefix') || '.');
    if (prefix === null) return json(res, 400, { error: 'bad prefix' });
    return json(res, 200, { files: listRecursive(root, prefix) });
  }

  if (url.pathname === '/v1/file' && req.method === 'GET') {
    const rel = sanitize(url.searchParams.get('path'));
    if (!rel) return json(res, 400, { error: 'bad path' });
    const full = path.join(root, rel);
    let stat;
    try {
      stat = fs.statSync(full);
    } catch {
      return json(res, 404, { error: 'not found' });
    }
    res.writeHead(200, {
      'Content-Type': 'application/octet-stream',
      'Content-Length': stat.size,
      'X-Mtime': String(Math.floor(stat.mtimeMs)),
    });
    fs.createReadStream(full).pipe(res);
    return;
  }

  if (url.pathname === '/v1/file' && req.method === 'PUT') {
    const rel = sanitize(url.searchParams.get('path'));
    if (!rel) return json(res, 400, { error: 'bad path' });
    const mtimeMs = Number(url.searchParams.get('mtime') || Date.now());

    let body;
    try {
      body = await readBody(req, MAX_FILE_BYTES);
    } catch {
      return json(res, 413, { error: 'too large' });
    }

    const full = path.join(root, rel);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    // Atomic within the user's own tree.
    const temp = full + '.tmp-' + crypto.randomBytes(6).toString('hex');
    fs.writeFileSync(temp, body);
    fs.renameSync(temp, full);
    const seconds = mtimeMs / 1000;
    fs.utimesSync(full, seconds, seconds);
    return json(res, 200, { ok: true, size: body.length });
  }

  return json(res, 404, { error: 'not found' });
});

server.listen(PORT, () => {
  console.log(`claude-bro sync server on :${PORT}, data at ${DATA_DIR}`);
});
