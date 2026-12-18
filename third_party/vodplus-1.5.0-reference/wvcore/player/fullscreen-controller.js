/**
 * WV 全屏控制器：原位铺满媒体与 iframe 路径，不搬移站点 DOM。
 * 作者 @ccfork
 */
(function () {
  if (window.WvFullscreenController) return;

  window.WvFullscreenController = function () {
    var snapshots = [];
    var protectedNodes = [];
    var observer = null;
    var activeMedia = null;
    var activeFrame = null;
    var scale = 0;

    function remember(node) {
      if (!node || !node.style || snapshots.some(function (item) { return item.node === node; })) return;
      snapshots.push({ node: node, style: node.getAttribute('style') });
    }

    function set(node, values) {
      if (!node || !node.style) return;
      remember(node);
      Object.keys(values).forEach(function (key) { node.style.setProperty(key, values[key], 'important'); });
      if (protectedNodes.indexOf(node) < 0) protectedNodes.push(node);
    }

    function frameStyle() {
      return {
        display: 'block', position: 'fixed', inset: '0', top: '0', left: '0',
        right: 'auto', bottom: 'auto', width: '100vw', height: '100vh',
        'min-width': '0', 'min-height': '0', 'max-width': 'none', 'max-height': 'none',
        margin: '0', padding: '0', transform: 'none', translate: 'none', rotate: 'none',
        scale: 'none', contain: 'none', filter: 'none', perspective: 'none',
        overflow: 'visible', 'clip-path': 'none', transition: 'none', animation: 'none',
        'box-sizing': 'border-box', 'z-index': '2147483647'
      };
    }

    function mediaStyle(media) {
      var fit = scale === 3 ? 'fill' : scale === 5 ? 'cover' : 'contain';
      if (scale === 6 && media.videoWidth && media.videoHeight) {
        var mediaRatio = media.videoWidth / media.videoHeight;
        var viewRatio = window.innerWidth / window.innerHeight;
        fit = Math.abs(mediaRatio - viewRatio) < 0.08 ? 'fill' : 'contain';
      }
      var values = frameStyle();
      values['object-fit'] = fit;
      values.background = '#000';
      if (scale === 1) values['aspect-ratio'] = '16 / 9';
      else if (scale === 2) {
        values['aspect-ratio'] = '4 / 3';
        values['object-fit'] = 'fill';
      } else values['aspect-ratio'] = 'auto';
      if (scale === 4) {
        values.width = 'auto';
        values.height = 'auto';
        values['max-width'] = '100vw';
        values['max-height'] = '100vh';
        values.top = '50%';
        values.left = '50%';
        values.transform = 'translate(-50%, -50%)';
      }
      return values;
    }

    function protect() {
      if (observer) observer.disconnect();
      observer = new MutationObserver(function (records) {
        // 修复站点改写时先停监听，避免自身写回 style 再次触发递归回调。
        observer.disconnect();
        records.forEach(function (record) {
          var node = record.target;
          if (node === activeMedia) set(node, mediaStyle(node));
          else if (protectedNodes.indexOf(node) >= 0) set(node, frameStyle());
        });
        observeProtected();
      });
      observeProtected();
    }

    function observeProtected() {
      if (!observer) return;
      protectedNodes.forEach(function (node) {
        observer.observe(node, { attributes: true, attributeFilter: ['style', 'class'] });
      });
    }

    function activatePath(node, stop) {
      var current = node;
      while (current && current !== stop) {
        set(current, frameStyle());
        current = current.parentElement;
      }
    }

    this.activateMedia = function (media, playerRoot, nextScale) {
      if (!media) return;
      if (activeMedia && activeMedia !== media) this.exit();
      activeMedia = media;
      scale = Number(nextScale) || 0;
      activatePath(media.parentElement, null);
      if (playerRoot) activatePath(playerRoot, null);
      set(document.documentElement, frameStyle());
      set(document.body, frameStyle());
      set(media, mediaStyle(media));
      protect();
    };

    this.activateFrame = function (frame) {
      if (!frame) return;
      if (activeFrame && activeFrame !== frame) this.exit();
      activeFrame = frame;
      activatePath(frame.parentElement, null);
      set(document.documentElement, frameStyle());
      set(document.body, frameStyle());
      set(frame, frameStyle());
      protect();
    };

    this.setScale = function (nextScale) {
      scale = Number(nextScale) || 0;
      if (activeMedia) set(activeMedia, mediaStyle(activeMedia));
    };

    this.exit = function () {
      if (observer) observer.disconnect();
      observer = null;
      for (var index = snapshots.length - 1; index >= 0; index--) {
        var item = snapshots[index];
        if (!item.node || !item.node.setAttribute) continue;
        if (item.style === null) item.node.removeAttribute('style');
        else item.node.setAttribute('style', item.style);
      }
      snapshots = [];
      protectedNodes = [];
      activeMedia = null;
      activeFrame = null;
    };
  };
})();
