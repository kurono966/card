const { WebSocketServer, WebSocket } = require('ws');
const { randomUUID } = require('node:crypto');

function createSignalingServer(options = {}) {
  const wss = new WebSocketServer({ ...options, maxPayload: 64 * 1024 });
  const clients = new Map();
  let waitingPlayer = null;

  function send(ws, data) {
    if (ws.readyState !== WebSocket.OPEN) return false;
    ws.send(JSON.stringify(data));
    return true;
  }

  wss.on('connection', (ws) => {
    const id = randomUUID();
    const client = { id, ws, partnerId: null };
    clients.set(id, client);
    ws.on('error', () => {}); // One socket failure must not terminate the server.

    ws.on('message', (message, isBinary) => {
      if (isBinary) return;
      let data;
      try {
        data = JSON.parse(message.toString());
      } catch {
        send(ws, { type: 'error', message: 'Invalid JSON' });
        return;
      }
      if (!data || typeof data !== 'object' || Array.isArray(data)) return;

      switch (data.type) {
        case 'join_matchmaking': {
          if (client.partnerId || waitingPlayer === client) return;
          if (waitingPlayer && waitingPlayer.ws.readyState !== WebSocket.OPEN) {
            waitingPlayer = null;
          }
          if (!waitingPlayer) {
            waitingPlayer = client;
            break;
          }
          const peer = waitingPlayer;
          waitingPlayer = null;
          peer.partnerId = id;
          client.partnerId = peer.id;
          send(peer.ws, { type: 'match_found', targetId: id, isHost: true });
          send(ws, { type: 'match_found', targetId: peer.id, isHost: false });
          break;
        }
        case 'signal': {
          // Only forward a valid signal to the sender's matched opponent.
          if (typeof data.targetId !== 'string' || data.targetId !== client.partnerId) return;
          if (!validSignal(data.signal)) return;
          const target = clients.get(client.partnerId);
          if (!target || target.partnerId !== id) return;
          send(target.ws, { type: 'signal', fromId: id, signal: data.signal });
          break;
        }
      }
    });

    ws.on('close', () => {
      if (waitingPlayer === client) waitingPlayer = null;
      const partner = clients.get(client.partnerId);
      if (partner) {
        partner.partnerId = null;
        send(partner.ws, { type: 'peer_disconnected' });
      }
      clients.delete(id);
    });
  });
  return wss;
}

function validSignal(signal) {
  if (!signal || typeof signal !== 'object' || Array.isArray(signal)) return false;
  if (signal.type === 'sdp') {
    return ['offer', 'answer'].includes(signal.sdp_type) && typeof signal.sdp === 'string';
  }
  if (signal.type === 'ice') {
    return typeof signal.mid === 'string' && Number.isInteger(signal.index) &&
      signal.index >= 0 && typeof signal.sdp === 'string';
  }
  return false;
}

if (require.main === module) {
  const port = process.env.PORT || 3001;
  createSignalingServer({ port });
  console.log(`[Signaling Server] Running on port ${port}`);
}

module.exports = { createSignalingServer, validSignal };
