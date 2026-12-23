// Runs at document start on YouTube pages inside the app's YouTube tab.
// Removes ad data before the player reads it, with a skip fallback.
(function () {
    'use strict';

    const host = location.hostname;
    if (host !== 'youtube.com' && !host.endsWith('.youtube.com')) return;
    if (window.__nuvioAdblock) return;

    const AD_KEYS = ['adPlacements', 'adSlots', 'playerAds', 'adBreakHeartbeatParams'];

    function pruneObject(value) {
        if (!value || typeof value !== 'object') return;
        for (const key of AD_KEYS) {
            if (key in value) delete value[key];
        }
    }

    function prune(value) {
        try {
            const entries = Array.isArray(value) ? value : [value];
            for (const entry of entries) {
                pruneObject(entry);
                if (entry && typeof entry === 'object') pruneObject(entry.playerResponse);
            }
        } catch (_) {
            // Never break the page over an unexpected response shape.
        }
        return value;
    }

    const nativeParse = JSON.parse;
    JSON.parse = function () {
        return prune(nativeParse.apply(this, arguments));
    };

    const nativeJson = Response.prototype.json;
    Response.prototype.json = function () {
        return nativeJson.apply(this, arguments).then(prune);
    };

    // The first video on a page load arrives as an inline global, not a request.
    let initialResponse;
    Object.defineProperty(window, 'ytInitialPlayerResponse', {
        configurable: true,
        get() { return initialResponse; },
        set(value) { initialResponse = prune(value); },
    });

    const style = document.createElement('style');
    style.textContent = [
        'ad-slot-renderer',
        'ytm-promoted-sparkles-web-renderer',
        'ytm-promoted-sparkles-text-search-renderer',
        'ytm-promoted-video-renderer',
        'ytm-companion-ad-renderer',
        'ytm-companion-slot',
        '#masthead-ad',
        '#player-ads',
    ].join(',') + '{display:none!important}';

    function addStyle() {
        const parent = document.head || document.documentElement;
        if (parent && !style.isConnected) parent.appendChild(style);
    }

    function skipShowingAd() {
        const player = document.querySelector('.html5-video-player.ad-showing, .html5-video-player.ad-interrupting');
        if (!player) return;
        const button = player.querySelector('.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button');
        if (button) button.click();
        const video = player.querySelector('video');
        if (video && Number.isFinite(video.duration) && video.currentTime < video.duration) {
            video.currentTime = video.duration;
        }
    }

    addStyle();
    document.addEventListener('DOMContentLoaded', addStyle);
    setInterval(function () {
        if (!document.hidden) skipShowingAd();
    }, 500);

    window.__nuvioAdblock = true;
})();
