/**
 * GET /app/version: the newest app release, so installed apps can offer an update.
 *
 * The APK is downloaded from the website, so Android never tells users about new versions.
 * Release steps: upload the APK, then raise latestBuild / latestVersion in app-version.json
 * and push (Render deploys it). minimumBuild: builds below it see an update they cannot hide.
 */
const fs = require('fs');
const path = require('path');
const express = require('express');

const VERSION_FILE = path.join(__dirname, '..', 'app-version.json');

function readAppVersion(file = VERSION_FILE) {
  const data = JSON.parse(fs.readFileSync(file, 'utf8'));
  const latestBuild = Number(data.latestBuild);
  if (!Number.isInteger(latestBuild) || latestBuild < 1 || typeof data.latestVersion !== 'string') {
    throw new Error('app-version.json needs latestVersion (text) and latestBuild (whole number)');
  }
  return {
    latestVersion: data.latestVersion,
    latestBuild,
    minimumBuild: Number.isInteger(Number(data.minimumBuild)) ? Number(data.minimumBuild) : 1,
    downloadUrl: data.downloadUrl || 'https://osudsheba.vercel.app/download',
    notesEn: data.notesEn || '',
    notesBn: data.notesBn || '',
  };
}

function createAppVersionRouter(file = VERSION_FILE) {
  const router = express.Router();
  router.get('/version', (req, res) => {
    try {
      res.set('Cache-Control', 'public, max-age=300');
      return res.json({ success: true, ...readAppVersion(file) });
    } catch (err) {
      console.error('[AppVersion]', err.message);
      return res.status(500).json({ success: false, error: 'VERSION_UNAVAILABLE' });
    }
  });
  return router;
}

module.exports = { createAppVersionRouter, readAppVersion };
