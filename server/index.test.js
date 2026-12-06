const test = require('node:test');
const assert = require('node:assert/strict');
const { once } = require('node:events');
const { WebSocket } = require('ws');
const { createSignalingServer, validSignal } = require('./index');

async function connect(url) {
  const ws = new WebSocket(url);
  ws.messages = [];
  ws.on('message', raw => ws.messages.push(JSON.parse(raw.toString())));
  await once(ws, 'open');
  return ws;
}
async function receive(ws, type) {
  const deadline = Date.now() + 2000;
  while (Date.now() < deadline) {
    const index = ws.messages.findIndex(message => message.type === type);
    if (index >= 0) return ws.messages.splice(index, 1)[0];
    await new Promise(resolve => setTimeout(resolve, 10));
  }
  throw new Error(`Timed out waiting for ${type}`);
}

test('signal schemas reject malformed payloads', () => {
  for (const signal of [null, [], {}, { type: 'sdp', sdp_type: 'other', sdp: '' }, { type: 'ice', mid: '0', index: -1, sdp: '' }]) {
    assert.equal(validSignal(signal), false);
  }
  assert.equal(validSignal({ type: 'sdp', sdp_type: 'offer', sdp: 'example' }), true);
});

test('malformed input survives, matches are isolated, disconnects release opponents', { timeout: 8000 }, async () => {
  const server = createSignalingServer({ host: '127.0.0.1', port: 0 });
  await once(server, 'listening');
  const sockets = [];
  try {
    const url = `ws://127.0.0.1:${server.address().port}`;
    const a = await connect(url); sockets.push(a);
    a.send('{');
    assert.equal((await receive(a, 'error')).message, 'Invalid JSON');
    for (const value of [null, [], 1, {}, { type: 'signal', signal: null }]) a.send(JSON.stringify(value));
    a.send(JSON.stringify({ type: 'join_matchmaking' }));
    a.send(JSON.stringify({ type: 'join_matchmaking' }));
    const b = await connect(url); sockets.push(b);
    b.send(JSON.stringify({ type: 'join_matchmaking' }));
    const matchA = await receive(a, 'match_found');
    const matchB = await receive(b, 'match_found');
    assert.equal(matchA.isHost, true);
    assert.equal(matchB.isHost, false);
    const c = await connect(url); sockets.push(c);
    const signal = { type: 'sdp', sdp_type: 'offer', sdp: 'example' };
    c.send(JSON.stringify({ type: 'signal', targetId: matchA.targetId, signal }));
    a.send(JSON.stringify({ type: 'signal', targetId: matchA.targetId, signal: [] }));
    a.send(JSON.stringify({ type: 'signal', targetId: matchA.targetId, signal }));
    const forwarded = await receive(b, 'signal');
    assert.equal(forwarded.fromId, matchB.targetId);
    assert.deepEqual(forwarded.signal, signal);
    await new Promise(resolve => setTimeout(resolve, 30));
    assert.equal(b.messages.filter(message => message.type === 'signal').length, 0);
    a.close();
    await receive(b, 'peer_disconnected');
    b.send(JSON.stringify({ type: 'join_matchmaking' }));
    c.send(JSON.stringify({ type: 'join_matchmaking' }));
    await receive(b, 'match_found');
    await receive(c, 'match_found');
  } finally {
    sockets.forEach(ws => ws.terminate());
    await new Promise(resolve => server.close(resolve));
  }
});
