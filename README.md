# Neocard

Neocard is a Godot card game with single-player and WebRTC online matches.

## Play in your browser

Once GitHub Pages is enabled and the `Publish Godot Web game` workflow has completed, open:

**https://kurono966.github.io/card/**

Choose **ONLINE MATCH** on both browsers to find an opponent. For a local game, choose **SINGLE PLAYER**.

## Development

Open `godot/project.godot` with Godot 4.6 or newer. The GitHub Actions workflow exports the Web preset and publishes it to GitHub Pages when files under `godot/` change.

Online matchmaking uses the WebSocket signaling service configured in `godot/scripts/WebRTCManager.gd`; the game data channel is peer-to-peer. Browser play requires a secure HTTPS page. STUN is configured for NAT traversal; some network pairs may require TURN support.
