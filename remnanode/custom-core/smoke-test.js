'use strict';

// Match Node 2.8.0's abstract Unix socket configuration loader, but use
// synthetic configuration and credentials. The core must not open listeners.
const http = require('node:http');
const { spawn } = require('node:child_process');

const socket = 'rw-ci-xray-config';
const endpoint = '/internal/get-config?token=fixture';
const config = JSON.stringify({
  log: { loglevel: 'warning' },
  inbounds: [
    { listen: '127.0.0.1', port: 1080, protocol: 'socks' },
  ],
  outbounds: [{ protocol: 'freedom', tag: 'direct' }],
});

let requests = 0;
const server = http.createServer((req, res) => {
  if (req.method !== 'GET' || req.url !== endpoint) {
    res.writeHead(404).end();
    return;
  }
  requests++;
  res.writeHead(200, { 'Content-Type': 'application/json' }).end(config);
});

server.on('error', (error) => {
  console.error(error);
  process.exitCode = 1;
});

server.listen('\0' + socket, () => {
  const child = spawn('/usr/local/bin/rw-core', [
    '-test', '-config', '@' + socket + ':' + endpoint, '-format', 'json',
  ], { stdio: 'inherit', timeout: 20000, killSignal: 'SIGKILL' });

  child.on('error', (error) => {
    console.error(error);
    process.exitCode = 1;
  });
  child.on('close', (code, signal) => {
    if (code !== 0 || signal || requests === 0) {
      console.error('Core config smoke test failed:', { code, signal, requests });
      process.exitCode = 1;
    } else {
      console.log('Core configuration loaded over an abstract Unix socket.');
    }
    server.closeAllConnections();
    server.close();
  });
});
