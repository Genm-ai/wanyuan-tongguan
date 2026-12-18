/**
 * WV frame Agent：接收原生媒体代次，在每个 frame 执行站点脚本并上报媒体事件。
 * 作者 @ccfork
 */
(function () {
  var bootstrap = window.__wvBootstrap;
  if (!bootstrap || window.__wvFrameAgentInstalled) return;
  window.__wvFrameAgentInstalled = true;

  var nativeBridge = window[bootstrap.objectName];
  if (!nativeBridge || !nativeBridge.postMessage) return;
  var token = bootstrap.token;
  var frameId = 'f' + Math.random().toString(36).slice(2) + Date.now().toString(36);
  var generation = 0;
  var config = {};
  var scriptsExecuted = false;
  var clickExecuted = false;
  var scriptRetryTimer = 0;
  var scriptRetryCount = 0;
  var managed = true;
  var scale = 0;
  var speed = 1;
  var playRequested = true;
  var previousMedia = null;
  var previousSrc = '';
  var waitingForTransition = false;
  var transitionSeen = false;
  var transitionMedia = null;
  var restoredRevision = -1;
  var fullscreen = new window.WvFullscreenController();

  function send(message) {
    message.token = token;
    message.frameId = frameId;
    nativeBridge.postMessage(JSON.stringify(message));
  }

  function playerRoot() {
    var selector = String(config.playerSelector || '').trim();
    if (!selector) return null;
    try { return document.querySelector(selector); }
    catch (error) { return null; }
  }

  function execute(kind) {
    var actions = window.__wvSiteActions;
    var action = actions && actions[kind];
    if (typeof action !== 'function') return;
    try {
      action.call(window);
      send({ type: 'scriptResult', generation: generation, kind: kind, success: true });
    } catch (error) {
      send({ type: 'scriptResult', generation: generation, kind: kind,
        success: false, error: String(error && error.message || error) });
    }
  }

  function executeScripts() {
    // Java 只会把该命令发给已选中的媒体 frame，无需再次套用父页面选择器。
    if (!observer.current()) return;
    var actions = window.__wvSiteActions;
    if (!actions || typeof actions.click !== 'function' || typeof actions.script !== 'function') {
      if (!scriptRetryTimer && scriptRetryCount++ < 20) {
        scriptRetryTimer = setTimeout(function () {
          scriptRetryTimer = 0;
          executeScripts();
        }, 50);
      }
      return;
    }
    // 保留历史协议的 click -> script 顺序，但每个 frame/媒体代次只执行一次。
    if (playRequested && !clickExecuted) {
      clickExecuted = true;
      execute('click');
    }
    if (!scriptsExecuted) {
      scriptsExecuted = true;
      execute('script');
    }
    if (playRequested) requestPlay(observer.current());
  }

  function requestPlay(media) {
    if (!media) return;
    try {
      var promise = media.play();
      if (promise && promise.catch) promise.catch(function () {});
    } catch (ignore) {}
  }

  function bubbleFullscreen() {
    if (window.parent === window) return;
    window.parent.postMessage({ __wv: true, token: token, type: 'childPlaying',
      generation: generation, frameId: frameId }, '*');
  }

  function onMedia(message, sourceMedia) {
    if (waitingForTransition && !transitionSeen) {
      var transitionEvent = /^(found|loadstart|loadedmetadata|emptied|waiting|stalled|seeking)$/;
      var sourceChanged = sourceMedia && previousMedia === sourceMedia
        && String(sourceMedia.currentSrc || sourceMedia.src || '') !== previousSrc;
      var detected = sourceMedia !== previousMedia || transitionEvent.test(message.event)
        || sourceChanged;
      if (detected) {
        transitionSeen = true;
        transitionMedia = sourceMedia;
        if (scriptsExecuted && playRequested && sourceMedia && sourceMedia.paused) requestPlay(sourceMedia);
        // 页面先播放、后设置时间轴时，时间轴事件本身也可确认新媒体已经起播。
        if (/^(seeking|seeked|timeupdate|progress|durationchange|loadedmetadata|loadeddata|canplay)$/.test(message.event)
            && sourceMedia && !sourceMedia.paused && Number(sourceMedia.readyState) >= 2) {
          observer.confirmAudioPlayback(sourceMedia);
        }
      }
      // 同 URL 切集的首轮扫描仍是上一集，不能拿旧 playing 提前结束加载态。
      if ((message.event === 'playing' || message.event === 'audioPlaying') && !transitionSeen) return;
    }
    // 切集完成前的 pause/ended 属于上一媒体，不能清除新一集的加载状态。
    if (waitingForTransition && /^(pause|ended)$/.test(message.event)) return;
    send(message);
    if (message.event === 'found') {
      var found = sourceMedia;
      if (found) {
        try { found.playbackRate = speed; } catch (ignore) {}
        if (scriptsExecuted && playRequested && found.paused
            && (!waitingForTransition || transitionSeen || found !== previousMedia)) {
          requestPlay(found);
        }
      }
    }
    if (message.event !== 'playing' && message.event !== 'audioPlaying') return;
    waitingForTransition = false;
    transitionMedia = sourceMedia;
    if (!managed) return;
    var media = sourceMedia || observer.current();
    fullscreen.activateMedia(media, playerRoot(), scale);
    bubbleFullscreen();
  }

  var observer = new window.WvMediaObserver(onMedia);

  function findChildFrame(source, root) {
    root = root || document;
    var frames = root.querySelectorAll ? root.querySelectorAll('iframe') : [];
    for (var index = 0; index < frames.length; index++) {
      try { if (frames[index].contentWindow === source) return frames[index]; }
      catch (ignore) {}
    }
    var nodes = root.querySelectorAll ? root.querySelectorAll('*') : [];
    for (var nodeIndex = 0; nodeIndex < nodes.length; nodeIndex++) {
      if (!nodes[nodeIndex].shadowRoot) continue;
      var nested = findChildFrame(source, nodes[nodeIndex].shadowRoot);
      if (nested) return nested;
    }
    return null;
  }

  window.addEventListener('message', function (event) {
    var message = event.data;
    // 通过父 frame 下发恢复可绕过后台失效的 reply proxy，支持跨域及嵌套 iframe。
    if (event.source === window.parent && window.parent !== window
        && message && message.__wvRestore === true && message.token === token) {
      control(message.payload || {});
      return;
    }
    if (!message || message.__wv !== true || message.token !== token
        || message.type !== 'childPlaying' || Number(message.generation) !== generation) return;
    var frame = findChildFrame(event.source);
    if (!frame || !managed) return;
    fullscreen.activateFrame(frame);
    bubbleFullscreen();
  }, true);

  function begin(message) {
    previousMedia = observer.current();
    waitingForTransition = !!previousMedia && !previousMedia.paused && !previousMedia.ended;
    previousSrc = waitingForTransition
      ? String(previousMedia.currentSrc || previousMedia.src || '') : '';
    transitionSeen = !waitingForTransition;
    transitionMedia = null;
    generation = Number(message.generation) || 0;
    restoredRevision = -1;
    config = message.config || {};
    managed = message.managed !== false;
    scale = Number(message.scale) || 0;
    speed = Number(message.speed) > 0 ? Number(message.speed) : 1;
    playRequested = message.playRequested !== false;
    observer.setPlaybackAllowed(playRequested);
    scriptsExecuted = false;
    clickExecuted = false;
    scriptRetryCount = 0;
    if (scriptRetryTimer) clearTimeout(scriptRetryTimer);
    scriptRetryTimer = 0;
    // 同文档切集保留旧媒体的铺满状态，避免缓冲期间退回网页原始角落。
    if (!managed) fullscreen.exit();
    observer.begin(generation, config);
  }

  function control(message) {
    if (message.type !== 'begin' && Number(message.generation) !== generation) return;
    var media = observer.current();
    if (message.type === 'begin') begin(message);
    else if (message.type === 'runScripts') executeScripts();
    else if (message.type === 'play') {
      playRequested = true;
      observer.setPlaybackAllowed(true);
      if (media && (!waitingForTransition || transitionSeen || media !== previousMedia)) {
        requestPlay(media);
      }
    } else if (message.type === 'pause') {
      playRequested = false;
      observer.setPlaybackAllowed(false);
      if (media) try { media.pause(); } catch (ignore) {}
    }
    else if (message.type === 'seek' && media) { try { media.currentTime = Number(message.seconds) || 0; } catch (ignore) {} }
    else if (message.type === 'scale') { scale = Number(message.scale) || 0; fullscreen.setScale(scale); }
    else if (message.type === 'speed') {
      speed = Number(message.speed) > 0 ? Number(message.speed) : 1;
      if (media) try { media.playbackRate = speed; } catch (ignore) {}
    }
    else if (message.type === 'managed') {
      managed = message.enabled !== false;
      if (!managed) fullscreen.exit();
      else if (media && !media.paused && !media.ended) {
        fullscreen.activateMedia(media, playerRoot(), scale);
        bubbleFullscreen();
      }
    } else if (message.type === 'foreground') {
      var revision = Number(message.restoreRevision) || 0;
      if (restoredRevision >= revision) return;
      restoredRevision = revision;
      for (var index = 0; index < window.frames.length; index++) {
        try { window.frames[index].postMessage({ __wvRestore: true, token: token, payload: message }, '*'); }
        catch (ignore) {}
      }
      send({ type: 'foregroundReady', generation: generation });
      if (message.targetFrameId && message.targetFrameId !== frameId) return;
      playRequested = message.playRequested !== false;
      observer.setPlaybackAllowed(playRequested);
      observer.refresh();
      media = observer.current();
      if (managed && media) {
        fullscreen.activateMedia(media, playerRoot(), scale);
        bubbleFullscreen();
      }
      if (media) {
        if (playRequested) requestPlay(media);
        else {
          try {
            media.pause();
            // 后台关闭返回沿用视频已有帧，不能通过同位置跳转触发站点重载。
            if (message.preservePlayback) return;
            // 可定位视频在暂停状态请求同位置帧，既不短暂播放也不改变用户进度。
            var position = Number(media.currentTime);
            var ranges = media.seekable;
            for (var range = 0; ranges && range < ranges.length; range++) {
              if (Number.isFinite(position) && position >= ranges.start(range) && position < ranges.end(range)) {
                media.currentTime = position;
                break;
              }
            }
          } catch (ignore) {}
        }
      }
    } else if (message.type === 'audioProbe' && managed
        && (!waitingForTransition || transitionSeen)
        && observer.confirmAudioPlayback(transitionMedia || media)) {
      media = transitionMedia || observer.current();
      fullscreen.activateMedia(media, playerRoot(), scale);
      bubbleFullscreen();
    } else if (message.type === 'stop') {
      if (scriptRetryTimer) clearTimeout(scriptRetryTimer);
      scriptRetryTimer = 0;
      fullscreen.exit();
      observer.release();
      if (media) { try { media.pause(); } catch (ignore) {} }
    }
  }

  nativeBridge.onmessage = function (event) {
    try { control(JSON.parse(String(event.data || '{}'))); }
    catch (error) { send({ type: 'agentError', generation: generation, error: String(error) }); }
  };

  // 原生前台恢复可直达主文档，避免后台后失效的 reply proxy 吞掉播放控制。
  window.__wvFrameAgentControl = control;

  send({ type: 'hello', generation: 0, mainFrame: window === window.top });
})();
