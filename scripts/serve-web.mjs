import http from 'node:http';
import { readFileSync, existsSync, statSync, realpathSync } from 'node:fs';
import { resolve, relative, isAbsolute, extname, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const webDir = realpathSync(resolve(root, 'web'));
const port = Number(process.env.PORT || 4173);

const mimeTypes = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.wasm': 'application/wasm',
  '.map': 'application/json; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
};

export function resolveSafeWebFile(requestUrl) {
  let rawPath = (requestUrl || '/').split('?')[0];
  try {
    rawPath = decodeURIComponent(rawPath);
  } catch {
    return null;
  }
  // Reject NUL bytes or Windows backslashes attempting sibling/parent traversal.
  if (rawPath.includes('\0') || rawPath.includes('\\')) {
    return null;
  }
  const relPath = rawPath === '/' ? 'index.html' : rawPath.replace(/^\/+/, '');
  const candidate = resolve(webDir, relPath);
  const rel = relative(webDir, candidate);
  if (rel.startsWith('..') || isAbsolute(rel)) {
    return null;
  }
  if (!existsSync(candidate)) {
    return null;
  }
  let realCandidate;
  try {
    realCandidate = realpathSync(candidate);
  } catch {
    return null;
  }
  const realRel = relative(webDir, realCandidate);
  if (realRel.startsWith('..') || isAbsolute(realRel)) {
    return null;
  }
  if (statSync(realCandidate).isDirectory()) {
    return null;
  }
  return realCandidate;
}

const isDirectRun =
  process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url);

export function createWebServer() {
  return http.createServer((req, res) => {
    const fullPath = resolveSafeWebFile(req.url);
    if (!fullPath) {
      res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('404 Not Found');
      return;
    }
    const ext = extname(fullPath);
    res.writeHead(200, {
      'Content-Type': mimeTypes[ext] || 'application/octet-stream',
      'Cache-Control': 'no-store',
    });
    res.end(readFileSync(fullPath));
  });

}

if (isDirectRun) {
  createWebServer().listen(port, '127.0.0.1', () => {
    console.log(`MoonBit Timeline Engine Web Demo running at http://127.0.0.1:${port}/`);
  });
}
