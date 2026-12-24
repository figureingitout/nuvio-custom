// Signs Jellyfin's web client in with Nuvio's session, so it opens without asking for a password.
// ServerWebPresenter.swift replaces __NUVIO_SERVER__ and runs this before the page's own scripts.
(function (server) {
  'use strict';
  try {
    if (window.top !== window || location.origin !== new URL(server.address).origin) return;
    // Once per opening, so switching user or signing out inside the page is respected.
    if (sessionStorage.getItem('nuvioSignedIn')) return;
    sessionStorage.setItem('nuvioSignedIn', '1');

    var saved = null;
    try { saved = JSON.parse(localStorage.getItem('jellyfin_credentials')); } catch (e) { /* start over */ }
    if (!saved || typeof saved !== 'object') saved = {};
    var servers = Array.isArray(saved.Servers) ? saved.Servers : [];
    var entry = servers.filter(function (item) { return item && item.Id === server.serverId; })[0];
    if (!entry) {
      entry = { Id: server.serverId };
      servers.push(entry);
    }
    entry.Name = server.name;
    entry.ManualAddress = server.address;
    entry.manualAddressOnly = true;
    entry.LastConnectionMode = 2;
    entry.UserId = server.userId;
    entry.AccessToken = server.token;
    entry.DateLastAccessed = Date.now();
    saved.Servers = servers;

    localStorage.setItem('jellyfin_credentials', JSON.stringify(saved));
    localStorage.setItem('enableAutoLogin', 'true');
    // The server ties a token to one device, so both clients have to be the same one.
    localStorage.setItem('_deviceId2', server.deviceId);
  } catch (e) { /* the page asks for a password instead */ }
})(__NUVIO_SERVER__);
