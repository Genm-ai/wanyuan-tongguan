/**
 * WV 媒体观察器：在当前 frame 内发现并监听 video/audio，包括动态 DOM 与 Shadow DOM。
 * 作者 @ccfork
 */
(function () {
  if (window.WvMediaObserver) return;

  window.WvMediaObserver = function (callback) {
    var generation = 0;
    var config = {};
    var roots = [];
    var observers = [];
    var bindings = [];
    var mediaIds = typeof WeakMap === 'function' ? new WeakMap() : null;
    var mediaList = [];
    var sequence = 0;
    var current = null;
    var playbackAllowed = true;
    var originalAttachShadow = null;
    var shadowHookInstalled = false;

    function safeQuery(scope, selector) {
      try { return scope && scope.querySelector ? scope.querySelector(selector) : null; }
      catch (ignore) { return null; }
    }

    function safeQueryAll(scope, selector) {
      try { return scope && scope.querySelectorAll ? scope.querySelectorAll(selector) : []; }
      catch (ignore) { return []; }
    }

    function idOf(media) {
      var id = mediaIds ? mediaIds.get(media) : media.__wvMediaId;
      if (id) return id;
      id = 'm' + (++sequence);
      if (mediaIds) mediaIds.set(media, id);
      else media.__wvMediaId = id;
      return id;
    }

    function containsMedia(node, media) {
      if (!node) return false;
      if (node === media) return true;
      try { return !!node.contains && node.contains(media); }
      catch (ignore) { return false; }
    }

    function targetPriority(media) {
      var selector = String(config.playerSelector || '').trim();
      if (selector) {
        for (var rootIndex = 0; rootIndex < roots.length; rootIndex++) {
          if (containsMedia(safeQuery(roots[rootIndex], selector), media)) return 300;
        }
      }
      var selectors = Array.isArray(config.selectors) ? config.selectors : [];
      for (var index = 0; index < selectors.length; index++) {
        for (var scopeIndex = 0; scopeIndex < roots.length; scopeIndex++) {
          var candidates = safeQueryAll(roots[scopeIndex], String(selectors[index] || ''));
          for (var candidateIndex = 0; candidateIndex < candidates.length; candidateIndex++) {
            if (containsMedia(candidates[candidateIndex], media)) return 300;
          }
        }
      }
      // 子 frame 无法匹配父文档的 iframe 选择器，实际播放事件仍属于有效候选。
      if (!selector && selectors.length === 0 || window !== window.top) return 100;
      return -1;
    }

    function visibilityBonus(media) {
      try {
        var rect = media.getBoundingClientRect();
        if (rect.width <= 0 || rect.height <= 0) return 0;
        return Math.min(50, Math.round(rect.width * rect.height / 10000));
      } catch (ignore) { return 0; }
    }

    function bufferedEnd(media) {
      try {
        var ranges = media.buffered;
        return ranges && ranges.length ? Number(ranges.end(ranges.length - 1)) || 0 : 0;
      } catch (ignore) { return 0; }
    }

    function report(media, event) {
      var priority = targetPriority(media);
      if (priority < 0) return;
      if (event === 'playing') current = media;
      callback({
        type: 'media',
        generation: generation,
        mediaId: idOf(media),
        event: event,
        kind: String(media.tagName || '').toLowerCase(),
        currentSrc: String(media.currentSrc || media.src || ''),
        currentTime: Number(media.currentTime) || 0,
        duration: Number.isFinite(Number(media.duration)) ? Number(media.duration) : -1,
        buffered: bufferedEnd(media),
        paused: !!media.paused,
        ended: !!media.ended,
        seeking: !!media.seeking,
        readyState: Number(media.readyState) || 0,
        videoWidth: Number(media.videoWidth) || 0,
        videoHeight: Number(media.videoHeight) || 0,
        priority: priority + visibilityBonus(media)
      }, media);
    }

    function watch(media) {
      if (!media || mediaList.indexOf(media) >= 0) return;
      mediaList.push(media);
      var events = ['loadstart', 'loadedmetadata', 'loadeddata', 'canplay', 'play', 'playing', 'pause',
        'waiting', 'stalled', 'seeking', 'seeked', 'ended', 'emptied', 'durationchange',
        'resize', 'timeupdate', 'progress', 'volumechange'];
      events.forEach(function (event) {
        var handler = function () {
          if (!playbackAllowed && (event === 'play' || event === 'playing')) {
            try { media.pause(); } catch (ignore) {}
            return;
          }
          report(media, event);
        };
        media.addEventListener(event, handler, true);
        bindings.push({ media: media, event: event, handler: handler });
      });
      report(media, 'found');
      if (!playbackAllowed) {
        try { media.pause(); } catch (ignore) {}
      }
      if (!media.paused && !media.ended && media.readyState >= 2) report(media, 'playing');
    }

    function scan(root) {
      var nodes = safeQueryAll(root, 'video,audio');
      for (var index = 0; index < nodes.length; index++) watch(nodes[index]);
      var elements = safeQueryAll(root, '*');
      for (var elementIndex = 0; elementIndex < elements.length; elementIndex++) {
        if (elements[elementIndex].shadowRoot) observeRoot(elements[elementIndex].shadowRoot);
      }
    }

    function observeRoot(root) {
      if (!root || roots.indexOf(root) >= 0) return;
      roots.push(root);
      scan(root);
      var observer = new MutationObserver(function (records) {
        records.forEach(function (record) {
          for (var index = 0; index < record.addedNodes.length; index++) {
            var node = record.addedNodes[index];
            if (!node || node.nodeType !== 1) continue;
            if (/^(video|audio)$/i.test(node.tagName || '')) watch(node);
            scan(node);
            if (node.shadowRoot) observeRoot(node.shadowRoot);
          }
        });
      });
      observer.observe(root, { childList: true, subtree: true });
      observers.push(observer);
    }

    function installShadowHook() {
      if (!window.Element || shadowHookInstalled) return;
      originalAttachShadow = Element.prototype.attachShadow;
      if (!originalAttachShadow) return;
      Element.prototype.attachShadow = function (options) {
        var shadow = originalAttachShadow.call(this, options);
        observeRoot(shadow);
        return shadow;
      };
      shadowHookInstalled = true;
    }

    function removeShadowHook() {
      if (!shadowHookInstalled || !window.Element || !originalAttachShadow) return;
      Element.prototype.attachShadow = originalAttachShadow;
      shadowHookInstalled = false;
    }

    this.begin = function (nextGeneration, nextConfig) {
      generation = Number(nextGeneration) || 0;
      config = nextConfig || {};
      current = null;
      mediaList = [];
      observers.forEach(function (observer) { observer.disconnect(); });
      observers = [];
      bindings.forEach(function (binding) {
        binding.media.removeEventListener(binding.event, binding.handler, true);
      });
      bindings = [];
      roots = [];
      installShadowHook();
      observeRoot(document);
      if (document.documentElement) observeRoot(document.documentElement);
      scan(document);
    };

    this.setPlaybackAllowed = function (allowed) {
      playbackAllowed = !!allowed;
      if (playbackAllowed) return;
      mediaList.forEach(function (media) {
        try { media.pause(); } catch (ignore) {}
      });
    };

    this.current = function () {
      if (current && current.isConnected) return current;
      for (var index = 0; index < mediaList.length; index++) {
        var media = mediaList[index];
        if (media.isConnected && !media.paused && !media.ended) return media;
      }
      for (var fallbackIndex = 0; fallbackIndex < mediaList.length; fallbackIndex++) {
        if (mediaList[fallbackIndex].isConnected) return mediaList[fallbackIndex];
      }
      return null;
    };

    this.mediaId = idOf;

    // 前台恢复只补扫连接中的媒体，保留当前媒体、代次和已执行的站点脚本。
    this.refresh = function () {
      scan(document);
      var media = this.current();
      if (media) report(media, 'progress');
    };

    this.confirmAudioPlayback = function (media) {
      media = media || this.current();
      if (!media || media.paused || media.ended || Number(media.readyState) < 2) return false;
      report(media, 'audioPlaying');
      return true;
    };

    this.release = function () {
      observers.forEach(function (observer) { observer.disconnect(); });
      bindings.forEach(function (binding) {
        binding.media.removeEventListener(binding.event, binding.handler, true);
      });
      observers = [];
      bindings = [];
      roots = [];
      mediaList = [];
      current = null;
      removeShadowHook();
    };
  };
})();
