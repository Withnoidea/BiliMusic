<div align="center">
  <img src="./src/assets/icon.png" width="112" height="112" alt="BiliMusic logo" />
  <h1>BiliMusic</h1>
  <p><strong>A desktop music library for discovering and listening to Bilibili music.</strong></p>
  <p><a href="./README.md">简体中文</a> · <a href="https://github.com/Withnoidea/BiliMusic">GitHub</a></p>
</div>

## v1.4.0

BiliMusic turns Bilibili videos into music-like tracks and combines them with local audio, playlists, lyrics and offline downloads.

- Discover public NetEase Cloud and QQ Music charts, then match songs against Bilibili videos by title, artist, version and duration.
- Fill missing local album artwork from public music metadata while keeping original audio files untouched.
- Download audio as tagged MP3, organize local libraries and continue listening offline.
- Sync playlists and audio through WebDAV, S3-compatible storage or a shared sync folder.
- Import playlists from NetEase Cloud Music and QQ Music.

## Screenshots

These screenshots are from the running BiliMusic desktop client. The account area is obscured.

<p align="center"><img src="./docs/screenshots/01-discovery.png" alt="Discover page with public chart matches" width="95%" /></p>
<p align="center"><img src="./docs/screenshots/02-recommendations.png" alt="Recommendations page with chart-backed song cards" width="95%" /></p>
<p align="center"><img src="./docs/screenshots/03-local-music.png" alt="Local music library with search, format filters, durations and artwork" width="95%" /></p>

The current client targets Windows, macOS and Linux desktop environments. Future mobile development is planned for Android and iOS; this repository does not contain mobile clients yet.

## Getting started

Requirements: Node.js 20 and npm.

```bash
git clone https://github.com/Withnoidea/BiliMusic.git
cd BiliMusic
npm ci
npm run electron:start
```

## Development and builds

```bash
npm run dev          # Start the Vite development server
npm run typecheck    # Check renderer and Electron TypeScript
npm run lint         # Lint renderer and Electron code
npm test             # Run regression tests
npm run build        # Build renderer and Electron main process
npm run electron:build
```

Release artifacts are written to `release/`. See [release guidance](docs/RELEASING.md), [cloud sync](docs/CLOUD_SYNC.md) and [chart discovery and artwork](docs/DISCOVERY_ARTWORK.md).

## Credits and license

BiliMusic is based on [HanversionOvO/BiliMusic](https://github.com/HanversionOvO/BiliMusic) and is distributed under the MIT License. Audio rights remain with their creators and Bilibili.
