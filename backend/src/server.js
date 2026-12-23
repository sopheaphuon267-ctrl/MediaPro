import express from 'express';
import cors from 'cors';
import helmet from 'helmet';
import morgan from 'morgan';
import 'dotenv/config';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { execFile } from 'child_process';

const app = express();
app.use(helmet());
app.use(cors());
app.use(express.json({ limit: '1mb' }));
app.use(morgan('dev'));

const COOKIES_PATH = path.join(os.homedir(), '.config', 'mediapro', 'cookies.txt');
const DEFAULT_NVM_NODE = path.join(
  os.homedir(),
  '.nvm',
  'versions',
  'node',
  'v26.15.0',
  'bin',
  'node'
);

function getYtDlpArgs(url, extraArgs = []) {
  const args = [];
  if (fs.existsSync(COOKIES_PATH) && fs.statSync(COOKIES_PATH).size > 0) {
    args.push('--cookies', COOKIES_PATH);
  }
  const nodeBin = fs.existsSync(DEFAULT_NVM_NODE) ? DEFAULT_NVM_NODE : process.execPath;
  if (nodeBin) {
    args.push('--js-runtimes', `node:${nodeBin}`);
  }
  return [...args, ...extraArgs, url];
}

app.get('/api/health', (_req, res) => {
  const hasCookies = fs.existsSync(COOKIES_PATH) && fs.statSync(COOKIES_PATH).size > 0;
  res.json({ ok: true, service: 'MediaPro API', version: '1.0.0', hasCookies });
});

app.get('/api/capabilities', (_req, res) => {
  res.json({
    directFileDownloads: true,
    supportedMediaTypes: ['video/mp4', 'video/webm', 'audio/mpeg', 'audio/mp4', 'audio/wav', 'audio/flac'],
    platformIntegrations: {
      facebook: 'official-permissioned-API-only',
      tiktok: 'official-permissioned-API-only',
    },
    note: 'The API does not bypass DRM, authentication, access controls, or platform download restrictions.',
  });
});

app.post('/api/validate-url', (req, res) => {
  const raw = req.body?.url;
  try {
    const u = new URL(raw);
    if (!['http:', 'https:'].includes(u.protocol)) {
      return res.status(400).json({ valid: false, error: 'Only HTTP and HTTPS URLs are supported.' });
    }
    res.json({
      valid: true,
      host: u.host,
      note: 'Validation does not guarantee that the resource is downloadable or that you have rights to it.',
    });
  } catch {
    res.status(400).json({ valid: false, error: 'A valid URL is required.' });
  }
});

app.post('/api/cookies/refresh', (req, res) => {
  const browser = ['firefox', 'chrome', 'chromium', 'brave'].includes(req.body?.browser)
    ? req.body.browser
    : 'firefox';
  const testUrl = req.body?.url || 'https://www.youtube.com/watch?v=dQw4w9WgXcQ';

  fs.mkdirSync(path.dirname(COOKIES_PATH), { recursive: true });

  const args = [
    '--cookies-from-browser', browser,
    '--cookies', COOKIES_PATH,
    '--skip-download',
    testUrl,
  ];

  execFile('yt-dlp', args, { timeout: 60000 }, (err, stdout, stderr) => {
    if (err) {
      return res.status(500).json({
        ok: false,
        browser,
        error: (stderr || err.message || '').trim(),
      });
    }
    const size = fs.existsSync(COOKIES_PATH) ? fs.statSync(COOKIES_PATH).size : 0;
    return res.json({
      ok: true,
      browser,
      cookiesPath: COOKIES_PATH,
      size,
      output: stdout.trim(),
    });
  });
});

// Helper export/usage note for local scripts: getYtDlpArgs(url, extraArgs)
export { getYtDlpArgs };

const port = Number(process.env.PORT || 3000);
const host = process.env.HOST || "127.0.0.1";
app.listen(port, host, () => {
  console.log(`MediaPro API listening on http://localhost:${port}`);
});