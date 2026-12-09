'use strict';

// Corner Coffee: the small shop this demo ships from a pull request to production.
// One process, no dependencies. It serves the page, the build facts at /version
// and a health check at /healthz.

const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');

const PORT = Number(process.env.PORT || 8080);
const PUBLIC_DIR = path.join(__dirname, 'public');

// Set when the container starts, by the Kubernetes manifest.
// The same image shows a different banner depending on where it runs.
const ENVIRONMENT = String(process.env.ENVIRONMENT || 'local').toLowerCase();

// Written into the image when it is built, by the pipeline.
const build = JSON.parse(fs.readFileSync(path.join(__dirname, 'build-info.json'), 'utf8'));
const VERSION = fs.readFileSync(path.join(__dirname, 'VERSION'), 'utf8').trim();

const commit = String(build.commit || 'unknown');
const facts = {
  environment: ENVIRONMENT,
  version: VERSION,
  commit,
  shortCommit: commit.slice(0, 7),
  message: String(build.message || ''),
  author: String(build.author || ''),
  pr: build.pr ? String(build.pr) : '',
  builtAt: String(build.builtAt || ''),
};

function escapeHtml(text) {
  return String(text)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function bannerText() {
  if (ENVIRONMENT === 'prod') return 'PROD';
  const name = ENVIRONMENT.toUpperCase();
  if (ENVIRONMENT === 'dev' && !facts.pr) return 'DEV · no PR deployed';
  return facts.pr ? `${name} · PR #${facts.pr}` : name;
}

function bannerClass() {
  if (ENVIRONMENT === 'prod') return 'env-prod';
  if (ENVIRONMENT === 'dev') return 'env-dev';
  return 'env-other';
}

// The pull request number is shown everywhere except production.
function pullRequestRow() {
  if (ENVIRONMENT === 'prod') return '';
  const value = facts.pr ? `#${escapeHtml(facts.pr)}` : 'none';
  return `<div><dt>Pull request</dt><dd data-testid="fact-pr">${value}</dd></div>`;
}

function renderPage() {
  const template = fs.readFileSync(path.join(PUBLIC_DIR, 'index.html'), 'utf8');
  const values = {
    bannerText: escapeHtml(bannerText()),
    bannerClass: bannerClass(),
    environment: escapeHtml(facts.environment),
    version: escapeHtml(facts.version),
    commit: escapeHtml(facts.commit),
    shortCommit: escapeHtml(facts.shortCommit),
    message: escapeHtml(facts.message),
    author: escapeHtml(facts.author),
    builtAt: escapeHtml(facts.builtAt),
    pullRequestRow: pullRequestRow(),
  };
  return template.replace(/\{\{(\w+)\}\}/g, (match, key) => (key in values ? values[key] : match));
}

const PAGE = renderPage();

const STATIC_FILES = {
  '/style.css': 'text/css; charset=utf-8',
  '/app.js': 'text/javascript; charset=utf-8',
  '/favicon.svg': 'image/svg+xml',
};

function send(res, status, type, body) {
  res.writeHead(status, {
    'Content-Type': type,
    'Content-Length': Buffer.byteLength(body),
    // Never cache: a reload must always show what is running now.
    'Cache-Control': 'no-store',
  });
  res.end(body);
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url, 'http://localhost');
  if (req.method !== 'GET' && req.method !== 'HEAD') {
    return send(res, 405, 'text/plain; charset=utf-8', 'Method not allowed\n');
  }
  if (url.pathname === '/' || url.pathname === '/index.html') {
    return send(res, 200, 'text/html; charset=utf-8', PAGE);
  }
  if (url.pathname === '/version') {
    return send(res, 200, 'application/json; charset=utf-8', JSON.stringify(facts, null, 2) + '\n');
  }
  if (url.pathname === '/healthz') {
    return send(res, 200, 'text/plain; charset=utf-8', 'ok\n');
  }
  if (STATIC_FILES[url.pathname]) {
    const body = fs.readFileSync(path.join(PUBLIC_DIR, url.pathname));
    return send(res, 200, STATIC_FILES[url.pathname], body);
  }
  return send(res, 404, 'text/plain; charset=utf-8', 'Not found\n');
});

server.listen(PORT, () => {
  console.log(`Corner Coffee ${facts.version} (${facts.shortCommit}) is serving ${facts.environment} on port ${PORT}`);
});

// Stop quickly when Kubernetes replaces the pod.
function shutdown() {
  server.close(() => process.exit(0));
  if (typeof server.closeAllConnections === 'function') server.closeAllConnections();
  setTimeout(() => process.exit(0), 2000).unref();
}
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
