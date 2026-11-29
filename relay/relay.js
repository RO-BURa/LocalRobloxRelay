// LocalRobloxRelay (Node version, no dependencies) - same behaviour as relay.ps1.
// Unofficial; not affiliated with or endorsed by Roblox Corporation. License: CC0 1.0.
// Lets Roblox Studio plugins read public *.roblox.com web APIs through
// 127.0.0.1: GET only, roblox.com hosts only, no cookies.
//
//   node relay.js            -> port 22600-22609 (first free one)
//   node relay.js 23000      -> that port only
const http = require('http');
const https = require('https');

const NAME = 'local-roblox-relay';
const VERSION = 1;
const PORT_BASE = 22600;
const PORT_COUNT = 10;
const CACHE_MS = 30000;
const HOST_PATTERN = /^[a-z0-9-]+(\.[a-z0-9-]+)*\.roblox\.com$/;

const cache = new Map();

function sendJson(res, code, obj) {
	const body = Buffer.from(JSON.stringify(obj));
	res.writeHead(code, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': body.length, Connection: 'close' });
	res.end(body);
}

function handle(req, res, port) {
	if (req.url === '/health') return sendJson(res, 200, { name: NAME, version: VERSION, port });
	if (req.method !== 'GET') return sendJson(res, 405, { error: 'only GET is relayed' });
	const rest = req.url.replace(/^\/+/, '');
	const hostName = rest.split(/[/?]/, 1)[0].toLowerCase();
	if (!HOST_PATTERN.test(hostName)) return sendJson(res, 403, { error: 'only *.roblox.com is relayed' });
	const url = 'https://' + rest;

	const hit = cache.get(url);
	if (hit && Date.now() - hit.at < CACHE_MS) {
		res.writeHead(200, { 'Content-Type': hit.type, 'Content-Length': hit.body.length, Connection: 'close' });
		console.log('cache', url);
		return res.end(hit.body);
	}
	const upstream = https.get(url, { headers: { 'User-Agent': 'LocalRobloxRelay/1', Accept: 'application/json' }, timeout: 15000 }, (up) => {
		const chunks = [];
		up.on('data', (c) => chunks.push(c));
		up.on('end', () => {
			const body = Buffer.concat(chunks);
			const type = up.headers['content-type'] || 'application/octet-stream';
			if (up.statusCode === 200) {
				cache.set(url, { at: Date.now(), type, body });
				if (cache.size > 500) cache.clear();
			}
			res.writeHead(up.statusCode, { 'Content-Type': type, 'Content-Length': body.length, Connection: 'close' });
			res.end(body);
			console.log(up.statusCode, url);
		});
	});
	upstream.on('timeout', () => upstream.destroy(new Error('upstream timeout')));
	upstream.on('error', (e) => {
		sendJson(res, 502, { error: e.message });
		console.log(502, url, e.message);
	});
}

function listen(candidates) {
	const port = candidates.shift();
	if (port === undefined) {
		console.error('no free port');
		process.exit(1);
	}
	const server = http.createServer((req, res) => handle(req, res, port));
	server.on('error', (e) => {
		if (e.code === 'EADDRINUSE') {
			console.log(`port ${port} is busy, trying the next one`);
			listen(candidates);
		} else throw e;
	});
	server.listen(port, '127.0.0.1', () => console.log(`LocalRobloxRelay v${VERSION} listening on http://127.0.0.1:${port}  (Ctrl+C to stop)`));
}

const fixed = Number(process.argv[2]);
listen(fixed > 0 ? [fixed] : Array.from({ length: PORT_COUNT }, (_, i) => PORT_BASE + i));
