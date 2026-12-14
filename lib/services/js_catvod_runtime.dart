import 'dart:convert';

import 'js_bridge.dart';

/// CatVod「路由型 js 接口」运行层。
///
/// 这类接口（如 2026-12-08 用户发的彩豆猫源）不导出任何函数，只给一个
/// `meta:{key,name,type}` 和一个 `api(app)`：`api` 被调用时往 app 上注册
/// 路由（`app.post('/homeVod', h)` 等），TVBox 那边再用 HTTP 逐路由请求。
/// 我们这边不起 HTTP，直接把 app 换成一个内存路由表，按需调 handler。
///
/// QuickJS 桥原生只给了 fetch / pdfa / pdfh / pd，没有 Node 运行时：
/// 两段垫片叠着垫——[_prelude] 给轻量路由型接口垫 Buffer/URL/process/
/// window 空壳/require 白名单；[_nodeShims] 再补一层 Node 核心模块
/// （events/util/stream/http/fs/crypto 子集等真实现），让 fangkuia/XPTV
/// 那种完整 Fastify 服务端打包的猫源也能整包加载枚举出站。垫不出来的
/// （AES 对称加解密、zlib 压缩、直连 TCP、子进程）在调用时抛中文
/// 错误，绝不静默返回空。
const String _prelude = r'''
(function(){
  if (typeof globalThis === 'undefined') return;

  function domEmpty(){ return null; }
  if (typeof globalThis.window === 'undefined') {
    globalThis.window = globalThis;
    globalThis.self = globalThis;
  }
  if (typeof globalThis.document === 'undefined') {
    globalThis.document = {
      createElement: function(){ return { style:{}, appendChild: domEmpty, setAttribute: domEmpty, addEventListener: domEmpty }; },
      createElementNS: function(){ return { style:{}, appendChild: domEmpty, setAttribute: domEmpty }; },
      querySelector: domEmpty,
      querySelectorAll: function(){ return []; },
      getElementById: domEmpty,
      getElementsByTagName: function(){ return []; },
      addEventListener: domEmpty,
      body: { appendChild: domEmpty, style:{} },
      head: { appendChild: domEmpty },
      documentElement: { style:{} },
      cookie: ''
    };
  }
  if (typeof globalThis.navigator === 'undefined') {
    globalThis.navigator = { userAgent: 'okhttp/4.12', platform: 'android', language: 'zh-CN' };
  }
  if (typeof globalThis.location === 'undefined') {
    globalThis.location = { href: 'https://localhost/', protocol: 'https:', host: 'localhost', origin: 'https://localhost' };
  }
  if (typeof globalThis.localStorage === 'undefined') {
    var mem = {};
    globalThis.localStorage = {
      getItem: function(k){ return Object.prototype.hasOwnProperty.call(mem, k) ? mem[k] : null; },
      setItem: function(k, v){ mem[k] = String(v); },
      removeItem: function(k){ delete mem[k]; },
      clear: function(){ mem = {}; }
    };
  }
  if (typeof globalThis.process === 'undefined') {
    globalThis.process = {
      env: {}, argv: [], version: 'v18.0.0', platform: 'android',
      nextTick: function(fn){ try { fn(); } catch (e) {} },
      hrtime: function(){ return [Math.floor(Date.now()/1000), 0]; },
      exit: function(){},
      on: function(){}
    };
  }
  if (typeof globalThis.queueMicrotask === 'undefined') {
    globalThis.queueMicrotask = function(fn){ try { Promise.resolve().then(fn); } catch (e) {} };
  }
  if (typeof globalThis.TextEncoder === 'undefined') {
    globalThis.TextEncoder = function(){};
    globalThis.TextEncoder.prototype.encode = function(str){
      var out = [];
      var s = String(str);
      for (var i = 0; i < s.length; i++) {
        var c = s.charCodeAt(i);
        if (c < 0x80) out.push(c);
        else if (c < 0x800) out.push(0xC0 | (c >> 6), 0x80 | (c & 63));
        else if (c < 0xD800 || c >= 0xE000) out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
        else { i++; var cc = 0x10000 + (((c & 0x3FF) << 10) | (s.charCodeAt(i) & 0x3FF));
          out.push(0xF0 | (cc >> 18), 0x80 | ((cc >> 12) & 63), 0x80 | ((cc >> 6) & 63), 0x80 | (cc & 63)); }
      }
      return out;
    };
  }
  if (typeof globalThis.TextDecoder === 'undefined') {
    globalThis.TextDecoder = function(){};
    globalThis.TextDecoder.prototype.decode = function(bytes){
      if (!bytes) return '';
      var arr = Array.prototype.slice.call(bytes);
      var s = '';
      for (var i = 0; i < arr.length;) {
        var b = arr[i++];
        if (b < 0x80) s += String.fromCharCode(b);
        else if (b < 0xE0) s += String.fromCharCode(((b & 31) << 6) | (arr[i++] & 63));
        else if (b < 0xF0) s += String.fromCharCode(((b & 15) << 12) | ((arr[i++] & 63) << 6) | (arr[i++] & 63));
        else { var cp = ((b & 7) << 18) | ((arr[i++] & 63) << 12) | ((arr[i++] & 63) << 6) | (arr[i++] & 63);
          cp -= 0x10000; s += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 1023)); }
      }
      return s;
    };
  }
  if (typeof globalThis.URL === 'undefined') {
    globalThis.URL = function(url, base){
      var full = String(url || '');
      if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(full)) {
        full = String(base).replace(/\/+$/, '') + '/' + full.replace(/^\/+/, '');
      }
      var m = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^\/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(full) || [];
      this.href = full;
      this.protocol = m[1] || '';
      var hostpart = m[2] || '';
      var at = hostpart.lastIndexOf('@');
      this.username = at >= 0 ? hostpart.slice(0, at).split(':')[0] : '';
      this.password = at >= 0 ? (hostpart.slice(0, at).split(':')[1] || '') : '';
      var hostport = at >= 0 ? hostpart.slice(at + 1) : hostpart;
      this.host = hostport;
      this.hostname = hostport.split(':')[0];
      this.port = hostport.split(':')[1] || '';
      this.pathname = m[3] || '/';
      this.search = m[4] || '';
      this.hash = m[5] || '';
      this.searchParams = new URLSearchParamsShim(this.search);
      this.toString = function(){ return full; };
    };
    globalThis.URLSearchParams = globalThis.URLSearchParams || function(init){
      var self = this;
      self._map = {};
      if (typeof init === 'string') {
        String(init).replace(/^\?/, '').split('&').forEach(function(pair){
          if (!pair) return;
          var kv = pair.split('=');
          self._map[decodeURIComponent(kv[0])] = decodeURIComponent(kv[1] || '');
        });
      } else if (init && typeof init === 'object') {
        Object.keys(init).forEach(function(k){ self._map[k] = String(init[k]); });
      }
      self.get = function(k){ return self._map[k] === undefined ? null : self._map[k]; };
      self.set = function(k, v){ self._map[k] = String(v); };
      self.append = function(k, v){ self._map[k] = String(v); };
      self.has = function(k){ return self._map[k] !== undefined; };
      self.delete = function(k){ delete self._map[k]; };
      self.toString = function(){
        return Object.keys(self._map).map(function(k){
          return encodeURIComponent(k) + '=' + encodeURIComponent(self._map[k]);
        }).join('&');
      };
    };
  }
  function URLSearchParamsShim(query){
    var self = this;
    self._map = {};
    String(query || '').replace(/^\?/, '').split('&').forEach(function(pair){
      if (!pair) return;
      var kv = pair.split('=');
      self._map[decodeURIComponent(kv[0])] = decodeURIComponent(kv[1] || '');
    });
    self.get = function(k){ return self._map[k] === undefined ? null : self._map[k]; };
    self.set = function(k, v){ self._map[k] = String(v); };
    self.toString = function(){
      return Object.keys(self._map).map(function(k){
        return encodeURIComponent(k) + '=' + encodeURIComponent(self._map[k]);
      }).join('&');
    };
  }
  if (typeof globalThis.URLSearchParams === 'undefined') {
    globalThis.URLSearchParams = URLSearchParamsShim;
  }

  if (typeof globalThis.Buffer === 'undefined') {
    var B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    function b64encode(bytes, urlSafe){
      var out = '';
      for (var i = 0; i < bytes.length; i += 3) {
        var b0 = bytes[i], b1 = bytes[i+1], b2 = bytes[i+2];
        out += B64.charAt(b0 >> 2);
        out += B64.charAt(((b0 & 3) << 4) | ((b1 || 0) >> 4));
        out += b1 === undefined ? '=' : B64.charAt(((b1 & 15) << 2) | ((b2 || 0) >> 6));
        out += b2 === undefined ? '=' : B64.charAt(b2 & 63);
      }
      if (urlSafe) out = out.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
      return out;
    }
    function b64decode(str){
      var clean = String(str || '').replace(/[-_]/g, function(c){ return c === '-' ? '+' : '/'; }).replace(/[^A-Za-z0-9+\/=]/g, '');
      while (clean.length % 4 !== 0) clean += '=';
      var out = [];
      for (var i = 0; i < clean.length; i += 4) {
        var c0 = B64.indexOf(clean.charAt(i)), c1 = B64.indexOf(clean.charAt(i+1));
        var c2 = B64.indexOf(clean.charAt(i+2)), c3 = B64.indexOf(clean.charAt(i+3));
        out.push((c0 << 2) | (c1 >> 4));
        if (c2 !== -1 && clean.charAt(i+2) !== '=') out.push(((c1 & 15) << 4) | (c2 >> 2));
        if (c3 !== -1 && clean.charAt(i+3) !== '=') out.push(((c2 & 3) << 6) | c3);
      }
      return out;
    }
    function utf8Bytes(str){
      if (typeof TextEncoder !== 'undefined') return new TextEncoder().encode(str);
      return new TextEncoder().encode(String(str));
    }
    function toBytes(value, encoding){
      if (value && value.__isBuffer) return Array.prototype.slice.call(value.bytes);
      if (value instanceof ArrayBuffer) return Array.prototype.slice.call(new Uint8Array(value));
      if (Array.isArray(value)) return value.slice();
      if (value && value.byteLength !== undefined) return Array.prototype.slice.call(new Uint8Array(value));
      var text = String(value === undefined || value === null ? '' : value);
      if (encoding === 'base64' || encoding === 'base64url') return b64decode(text);
      if (encoding === 'hex') {
        var out = [];
        for (var i = 0; i + 1 < text.length; i += 2) out.push(parseInt(text.substr(i, 2), 16));
        return out;
      }
      return utf8Bytes(text);
    }
    function BufferShim(bytes){
      var arr = bytes || [];
      this.bytes = arr;
      this.length = arr.length;
      this.__isBuffer = true;
      this.toString = function(encoding){
        var enc = String(encoding || 'utf8').toLowerCase();
        if (enc === 'base64' || enc === 'base64url') return b64encode(arr, enc === 'base64url');
        if (enc === 'hex') return arr.map(function(b){ return ('0' + (b & 255).toString(16)).slice(-2); }).join('');
        var bins = arr.map(function(b){ return String.fromCharCode(b & 255); }).join('');
        try { return decodeURIComponent(escape(bins)); } catch (e) { return bins; }
      };
      this.toJSON = function(){ return { type: 'Buffer', data: arr }; };
      this.slice = function(a, b){ return new BufferShim(arr.slice(a, b)); };
      this.subarray = this.slice;
    }
    BufferShim.from = function(value, encoding){ return new BufferShim(toBytes(value, encoding)); };
    BufferShim.alloc = function(size, fill){
      var out = [];
      for (var i = 0; i < size; i++) out.push(typeof fill === 'number' ? fill : 0);
      return new BufferShim(out);
    };
    BufferShim.concat = function(list){
      var out = [];
      (list || []).forEach(function(buf){
        out = out.concat(toBytes(buf));
      });
      return new BufferShim(out);
    };
    BufferShim.isBuffer = function(value){ return !!(value && value.__isBuffer); };
    globalThis.Buffer = BufferShim;
  }

  if (typeof globalThis.require === 'undefined') {
    globalThis.require = function(name){
      var mod = String(name || '');
      if (mod === 'node:crypto' || mod === 'crypto') {
        return {
          createHash: function(){ throw new Error('这个接口用到 Node 的 crypto 模块，当前引擎跑不了'); },
          createDecipheriv: function(){ throw new Error('这个接口用到 AES 解密（node:crypto），当前引擎跑不了'); },
          createCipheriv: function(){ throw new Error('这个接口用到 AES 加密（node:crypto），当前引擎跑不了'); },
          randomBytes: function(n){
            var out = [];
            for (var i = 0; i < (n || 16); i++) out.push(Math.floor(Math.random() * 256));
            return Buffer.from(out);
          },
          randomUUID: function(){
            return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function(c){
              var r = Math.random() * 16 | 0;
              return (c === 'x' ? r : ((r & 3) | 8)).toString(16);
            });
          }
        };
      }
      if (mod === 'cheerio') {
        throw new Error('这个接口用到 cheerio 解析网页，当前引擎跑不了');
      }
      throw new Error('当前引擎没有 ' + mod + ' 这个模块');
    };
  }
})();
''';

/// Node 核心垫片（2026-12-08 A 批本地验证：XPTV dist/index.js 整包
/// 加载枚举 21 站、Jable home/category 路由跑通）。独立 IIFE，捕获宿主
/// request/fetch 与旧 require 后升级全局与 require 分发，必须拼在
/// [_prelude] 之后、用户脚本之前。已知边界：宿主 request 只回正文
/// （http 响应固定 200+空头）、定时器虚拟时钟、fs 内存 VFS 不跨 eval
/// 持久、随机数非 CSPRNG。
const String _nodeShims = r'''
/* Node core shim layer for the CatVod runtime (append after the existing
   _prelude in js_catvod_runtime.dart). Goal: let real-world Node bundles
   (e.g. fangkuia/XPTV dist/index.js, a Fastify app) load in the shell's
   QuickJS and register their meta/api sites. Capabilities that cannot be
   provided honestly throw Chinese errors instead of faking success.
   No network server is ever listened on: http listen() is a safe no-op,
   http client requests delegate to the host synchronous request(). */
(function () {
  if (typeof globalThis === 'undefined') return;
  var G = globalThis;
  var hostRequest = typeof G.request === 'function' ? G.request : null;
  var hostFetch = typeof G.fetch === 'function' ? G.fetch : null;
  var prevRequire = typeof G.require === 'function' ? G.require : null;

  function zhError(msg) { return new Error(msg); }
  function notImpl(what) {
    return function () { throw zhError('这个接口用到 ' + what + '，当前引擎跑不了'); };
  }
  function noop() {}
  function isObj(v) { return v !== null && typeof v === 'object'; }

  /* ---------- text codecs ---------- */
  function utf8Encode(str) {
    var s = String(str), out = [];
    for (var i = 0; i < s.length; i++) {
      var c = s.charCodeAt(i);
      if (c < 0x80) out.push(c);
      else if (c < 0x800) out.push(0xC0 | (c >> 6), 0x80 | (c & 63));
      else if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
        var c2 = s.charCodeAt(++i);
        var cp = 0x10000 + (((c & 0x3FF) << 10) | (c2 & 0x3FF));
        out.push(0xF0 | (cp >> 18), 0x80 | ((cp >> 12) & 63),
                 0x80 | ((cp >> 6) & 63), 0x80 | (cp & 63));
      } else if (c >= 0xD800 && c <= 0xDFFF) {
        out.push(0xEF, 0xBF, 0xBD); /* replacement char */
      } else {
        out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
      }
    }
    return out;
  }
  function utf8Decode(bytes) {
    var s = '';
    for (var i = 0; i < bytes.length;) {
      var b = bytes[i++];
      if (b < 0x80) s += String.fromCharCode(b);
      else if (b >= 0xC2 && b < 0xE0 && i < bytes.length) {
        s += String.fromCharCode(((b & 31) << 6) | (bytes[i++] & 63));
      } else if (b >= 0xE0 && b < 0xF0 && i + 1 < bytes.length) {
        s += String.fromCharCode(((b & 15) << 12) | ((bytes[i++] & 63) << 6) | (bytes[i++] & 63));
      } else if (b >= 0xF0 && b < 0xF5 && i + 2 < bytes.length) {
        var cp = ((b & 7) << 18) | ((bytes[i++] & 63) << 12) |
                 ((bytes[i++] & 63) << 6) | (bytes[i++] & 63);
        cp -= 0x10000;
        s += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 1023));
      } else s += '\uFFFD';
    }
    return s;
  }
  function bytesOf(value) {
    if (value == null) return [];
    if (Array.isArray(value)) return value.map(function (b) { return b & 255; });
    if (value instanceof ArrayBuffer) return Array.prototype.slice.call(new Uint8Array(value));
    if (ArrayBuffer.isView(value)) {
      return Array.prototype.slice.call(new Uint8Array(value.buffer, value.byteOffset, value.byteLength));
    }
    if (value.__isBuffer && Array.isArray(value.bytes)) return value.bytes.slice();
    return utf8Encode(String(value));
  }

  function NodeTextEncoder() { this.encoding = 'utf-8'; }
  NodeTextEncoder.prototype.encode = function (str) {
    return new Uint8Array(utf8Encode(str === undefined ? '' : String(str)));
  };
  NodeTextEncoder.prototype.encodeInto = function (str, dest) {
    var bytes = utf8Encode(String(str));
    var n = Math.min(bytes.length, dest.length);
    for (var i = 0; i < n; i++) dest[i] = bytes[i];
    return { read: String(str).length, written: n };
  };
  function NodeTextDecoder(label, options) {
    var enc = String(label || 'utf-8').toLowerCase();
    if (['utf-8', 'utf8', 'unicode-1-1-utf-8'].indexOf(enc) >= 0) this.encoding = 'utf-8';
    else if (['utf-16le', 'utf-16', 'ucs-2', 'ucs2'].indexOf(enc) >= 0) this.encoding = 'utf-16le';
    else if (['latin1', 'iso-8859-1', 'ascii', 'us-ascii', 'windows-1252'].indexOf(enc) >= 0) this.encoding = 'latin1';
    else throw zhError('当前引擎不支持文本编码 ' + enc);
    this.fatal = !!(options && options.fatal);
    this.ignoreBOM = !!(options && options.ignoreBOM);
  }
  NodeTextDecoder.prototype.decode = function (input) {
    if (input === undefined || input === null) return '';
    var bytes = bytesOf(input);
    if (this.encoding === 'utf-16le') {
      var s = '';
      for (var i = 0; i + 1 < bytes.length; i += 2) {
        s += String.fromCharCode(bytes[i] | (bytes[i + 1] << 8));
      }
      return s;
    }
    if (this.encoding === 'latin1') {
      return bytes.map(function (b) { return String.fromCharCode(b); }).join('');
    }
    if (!this.ignoreBOM && bytes[0] === 0xEF && bytes[1] === 0xBB && bytes[2] === 0xBF) {
      bytes = bytes.slice(3);
    }
    return utf8Decode(bytes);
  };
  G.TextEncoder = NodeTextEncoder;
  G.TextDecoder = NodeTextDecoder;

  /* ---------- Buffer (Uint8Array subclass) ---------- */
  var B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  function b64Encode(bytes, urlSafe) {
    var out = '';
    for (var i = 0; i < bytes.length; i += 3) {
      var b0 = bytes[i], b1 = bytes[i + 1], b2 = bytes[i + 2];
      out += B64.charAt(b0 >> 2);
      out += B64.charAt(((b0 & 3) << 4) | ((b1 || 0) >> 4));
      out += b1 === undefined ? '=' : B64.charAt(((b1 & 15) << 2) | ((b2 || 0) >> 6));
      out += b2 === undefined ? '=' : B64.charAt(b2 & 63);
    }
    if (urlSafe) out = out.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    return out;
  }
  function b64Decode(str) {
    var clean = String(str || '').replace(/[-_]/g, function (c) { return c === '-' ? '+' : '/'; })
      .replace(/[^A-Za-z0-9+\/=]/g, '');
    while (clean.length % 4 !== 0) clean += '=';
    var out = [];
    for (var i = 0; i < clean.length; i += 4) {
      var c0 = B64.indexOf(clean.charAt(i)), c1 = B64.indexOf(clean.charAt(i + 1));
      var c2 = B64.indexOf(clean.charAt(i + 2)), c3 = B64.indexOf(clean.charAt(i + 3));
      if (c0 < 0 || c1 < 0) break;
      out.push(((c0 << 2) | (c1 >> 4)) & 255);
      if (c2 >= 0 && clean.charAt(i + 2) !== '=') out.push((((c1 & 15) << 4) | (c2 >> 2)) & 255);
      if (c3 >= 0 && clean.charAt(i + 3) !== '=') out.push((((c2 & 3) << 6) | c3) & 255);
    }
    return out;
  }
  function normEnc(enc) {
    var e = String(enc || 'utf8').toLowerCase().replace(/[-_]/g, '');
    if (e === 'utf8') return 'utf8';
    if (e === 'base64') return 'base64';
    if (e === 'base64url') return 'base64url';
    if (e === 'hex') return 'hex';
    if (e === 'latin1' || e === 'binary' || e === 'iso88591') return 'latin1';
    if (e === 'ascii') return 'ascii';
    if (e === 'utf16le' || e === 'ucs2') return 'utf16le';
    return e;
  }
  function stringToBytes(str, enc) {
    var e = normEnc(enc), s = String(str);
    if (e === 'base64' || e === 'base64url') return b64Decode(s);
    if (e === 'hex') {
      var out = [];
      var clean = s.replace(/[^0-9a-fA-F]/g, '');
      for (var i = 0; i + 1 < clean.length; i += 2) out.push(parseInt(clean.substr(i, 2), 16));
      return out;
    }
    if (e === 'latin1' || e === 'ascii') {
      var o = [];
      for (var j = 0; j < s.length; j++) o.push(s.charCodeAt(j) & (e === 'ascii' ? 127 : 255));
      return o;
    }
    if (e === 'utf16le') {
      var u = [];
      for (var k = 0; k < s.length; k++) {
        var c = s.charCodeAt(k);
        u.push(c & 255, (c >> 8) & 255);
      }
      return u;
    }
    return utf8Encode(s);
  }
  function bytesToString(bytes, enc) {
    var e = normEnc(enc);
    if (e === 'base64') return b64Encode(bytes, false);
    if (e === 'base64url') return b64Encode(bytes, true);
    if (e === 'hex') return bytes.map(function (b) { return ('0' + (b & 255).toString(16)).slice(-2); }).join('');
    if (e === 'latin1' || e === 'ascii' || e === 'binary') {
      return bytes.map(function (b) { return String.fromCharCode(b & 255); }).join('');
    }
    if (e === 'utf16le') {
      var s = '';
      for (var i = 0; i + 1 < bytes.length; i += 2) s += String.fromCharCode(bytes[i] | (bytes[i + 1] << 8));
      return s;
    }
    return utf8Decode(bytes);
  }

  class NodeBuffer extends Uint8Array {
    constructor(value, encodingOrOffset, length) {
      if (typeof value === 'number') super(value);
      else if (typeof value === 'string') super(stringToBytes(value, encodingOrOffset));
      else if (value instanceof ArrayBuffer) super(value, encodingOrOffset || 0, length);
      else if (ArrayBuffer.isView(value) || Array.isArray(value)) super(bytesOf(value));
      else if (value && value.__isBuffer) super(value.bytes || []);
      else super(0);
    }
    static from(value, encodingOrOffset, length) {
      if (typeof value === 'string') return new NodeBuffer(stringToBytes(value, encodingOrOffset));
      if (value instanceof ArrayBuffer) {
        return new NodeBuffer(new Uint8Array(value, encodingOrOffset || 0, length));
      }
      return new NodeBuffer(bytesOf(value));
    }
    static alloc(size, fill, encoding) {
      var buf = new NodeBuffer(size);
      if (fill !== undefined) buf.fill(fill, 0, size, encoding);
      return buf;
    }
    static allocUnsafe(size) { return new NodeBuffer(size); }
    static allocUnsafeSlow(size) { return new NodeBuffer(size); }
    static concat(list, totalLength) {
      var parts = (list || []).map(function (b) { return bytesOf(b); });
      var total = totalLength;
      if (total === undefined) total = parts.reduce(function (a, p) { return a + p.length; }, 0);
      var out = new NodeBuffer(total), off = 0;
      for (var i = 0; i < parts.length && off < total; i++) {
        var n = Math.min(parts[i].length, total - off);
        for (var j = 0; j < n; j++) out[off + j] = parts[i][j];
        off += n;
      }
      return out;
    }
    static byteLength(value, encoding) {
      if (typeof value === 'string') return stringToBytes(value, encoding).length;
      return bytesOf(value).length;
    }
    static isBuffer(v) { return v instanceof NodeBuffer; }
    static isEncoding(enc) {
      return ['utf8', 'base64', 'base64url', 'hex', 'latin1', 'ascii', 'binary', 'utf16le', 'ucs2']
        .indexOf(normEnc(enc)) >= 0;
    }
    static compare(a, b) {
      var x = bytesOf(a), y = bytesOf(b);
      var n = Math.min(x.length, y.length);
      for (var i = 0; i < n; i++) if (x[i] !== y[i]) return x[i] < y[i] ? -1 : 1;
      return x.length === y.length ? 0 : (x.length < y.length ? -1 : 1);
    }
    toString(encoding, start, end) {
      var s = start === undefined ? 0 : Math.max(0, start);
      var e = end === undefined ? this.length : Math.min(this.length, end);
      return bytesToString(Array.prototype.slice.call(this, s, e), encoding);
    }
    write(string, offset, length, encoding) {
      if (typeof offset === 'string') { encoding = offset; offset = 0; }
      if (typeof length === 'string') { encoding = length; length = undefined; }
      offset = offset || 0;
      var bytes = stringToBytes(String(string), encoding);
      var n = Math.min(bytes.length, this.length - offset,
                       length === undefined ? bytes.length : length);
      for (var i = 0; i < n; i++) this[offset + i] = bytes[i];
      return n;
    }
    fill(value, start, end, encoding) {
      if (typeof start === 'string') { encoding = start; start = 0; }
      if (typeof end === 'string') { encoding = end; end = undefined; }
      start = start || 0;
      end = end === undefined ? this.length : Math.min(this.length, end);
      var bytes = typeof value === 'number' ? [value & 255] : stringToBytes(String(value), encoding);
      if (!bytes.length) bytes = [0];
      for (var i = start; i < end; i++) this[i] = bytes[(i - start) % bytes.length];
      return this;
    }
    copy(target, targetStart, sourceStart, sourceEnd) {
      targetStart = targetStart || 0;
      sourceStart = sourceStart || 0;
      sourceEnd = sourceEnd === undefined ? this.length : Math.min(this.length, sourceEnd);
      var n = Math.max(0, Math.min(sourceEnd - sourceStart, target.length - targetStart));
      for (var i = 0; i < n; i++) target[targetStart + i] = this[sourceStart + i];
      return n;
    }
    slice(start, end) { return this.subarray(start, end); }
    equals(other) { return NodeBuffer.compare(this, other) === 0; }
    compare(other, targetStart, targetEnd, sourceStart, sourceEnd) {
      var a = Array.prototype.slice.call(this, sourceStart || 0,
        sourceEnd === undefined ? this.length : sourceEnd);
      var b = bytesOf(other).slice(targetStart || 0,
        targetEnd === undefined ? undefined : targetEnd);
      return NodeBuffer.compare(a, b);
    }
    indexOf(value, byteOffset, encoding) {
      if (typeof byteOffset === 'string') { encoding = byteOffset; byteOffset = 0; }
      var needle = typeof value === 'number' ? [value & 255] : stringToBytes(String(value), encoding);
      if (!needle.length) return Math.min(byteOffset || 0, this.length);
      outer: for (var i = byteOffset || 0; i + needle.length <= this.length; i++) {
        for (var j = 0; j < needle.length; j++) if (this[i + j] !== needle[j]) continue outer;
        return i;
      }
      return -1;
    }
    lastIndexOf(value, byteOffset, encoding) {
      var needle = typeof value === 'number' ? [value & 255] : stringToBytes(String(value), encoding);
      var start = byteOffset === undefined ? this.length - needle.length : byteOffset;
      outer: for (var i = Math.min(start, this.length - needle.length); i >= 0; i--) {
        for (var j = 0; j < needle.length; j++) if (this[i + j] !== needle[j]) continue outer;
        return i;
      }
      return -1;
    }
    includes(value, byteOffset, encoding) { return this.indexOf(value, byteOffset, encoding) >= 0; }
    toJSON() { return { type: 'Buffer', data: Array.prototype.slice.call(this) }; }
    swap16() { for (var i = 0; i + 1 < this.length; i += 2) { var t = this[i]; this[i] = this[i+1]; this[i+1] = t; } return this; }
    swap32() { for (var i = 0; i + 3 < this.length; i += 4) { var a=this[i],b=this[i+1]; this[i]=this[i+3]; this[i+1]=this[i+2]; this[i+2]=b; this[i+3]=a; } return this; }
    swap64() { for (var i = 0; i + 7 < this.length; i += 8) { for (var j=0;j<4;j++){ var t=this[i+j]; this[i+j]=this[i+7-j]; this[i+7-j]=t; } } return this; }
  }
  /* numeric read/write via DataView */
  ['UInt8','Int8','UInt16LE','UInt16BE','Int16LE','Int16BE',
   'UInt32LE','UInt32BE','Int32LE','Int32BE','FloatLE','FloatBE','DoubleLE','DoubleBE']
  .forEach(function (name) {
    var dvName = name.replace(/(LE|BE)$/, '').replace('UInt', 'Uint');
    NodeBuffer.prototype['read' + name] = function (offset) {
      var dv = new DataView(this.buffer, this.byteOffset, this.byteLength);
      return dv['get' + dvName](offset || 0,
        name.indexOf('LE') >= 0 ? true : (name.indexOf('BE') >= 0 ? false : undefined));
    };
    NodeBuffer.prototype['write' + name] = function (value, offset) {
      var dv = new DataView(this.buffer, this.byteOffset, this.byteLength);
      dv['set' + dvName](offset || 0, value,
        name.indexOf('LE') >= 0 ? true : (name.indexOf('BE') >= 0 ? false : undefined));
      return (offset || 0) + (name.indexOf('8') >= 0 ? 1 : name.indexOf('16') >= 0 ? 2 :
        name.indexOf('Double') >= 0 ? 8 : 4);
    };
  });
  ['readUIntLE','readUIntBE','readIntLE','readIntBE'].forEach(function (name) {
    NodeBuffer.prototype[name] = function (offset, byteLength) {
      var v = 0, le = name.indexOf('LE') >= 0;
      for (var i = 0; i < byteLength; i++) {
        var b = this[(offset || 0) + (le ? i : byteLength - 1 - i)];
        v += b * Math.pow(256, i);
      }
      if (name.indexOf('readInt') === 0 && byteLength > 0 &&
          (this[(offset || 0) + (le ? byteLength - 1 : 0)] & 0x80)) {
        v -= Math.pow(256, byteLength);
      }
      return v;
    };
  });
  ['writeUIntLE','writeUIntBE','writeIntLE','writeIntBE'].forEach(function (name) {
    NodeBuffer.prototype[name] = function (value, offset, byteLength) {
      var le = name.indexOf('LE') >= 0, v = value;
      for (var i = 0; i < byteLength; i++) {
        this[(offset || 0) + (le ? i : byteLength - 1 - i)] = v & 255;
        v = Math.floor(v / 256);
      }
      return (offset || 0) + byteLength;
    };
  });
  NodeBuffer.poolSize = 8192;
  NodeBuffer.transcode = notImpl('Buffer.transcode');
  G.Buffer = NodeBuffer;

  /* ---------- EventEmitter ---------- */
  var kCapture = Symbol('kCapture');
  function EventEmitter(options) {
    this._events = Object.create(null);
    this._eventsCount = 0;
    this._maxListeners = undefined;
    this[kCapture] = !!(options && options.captureRejections);
  }
  EventEmitter.prototype.setMaxListeners = function (n) { this._maxListeners = n; return this; };
  EventEmitter.prototype.getMaxListeners = function () {
    return this._maxListeners === undefined ? EventEmitter.defaultMaxListeners : this._maxListeners;
  };
  EventEmitter.defaultMaxListeners = 10;
  EventEmitter.prototype.eventNames = function () { return Object.keys(this._events); };
  EventEmitter.prototype.listenerCount = function (name) {
    var a = this._events[name];
    return a ? a.length : 0;
  };
  EventEmitter.prototype.listeners = function (name) {
    return (this._events[name] || []).map(function (f) { return f.listener || f; });
  };
  EventEmitter.prototype.rawListeners = function (name) {
    return (this._events[name] || []).slice();
  };
  function addListener(emitter, name, fn, prepend) {
    if (typeof fn !== 'function') throw new TypeError('The "listener" argument must be of type function');
    if (!emitter._events) { emitter._events = Object.create(null); emitter._eventsCount = 0; }
    if (emitter._events.newListener) emitter.emit('newListener', name, fn.listener || fn);
    var arr = emitter._events[name];
    if (!arr) { emitter._events[name] = [fn]; emitter._eventsCount++; }
    else if (prepend) arr.unshift(fn); else arr.push(fn);
    return emitter;
  }
  EventEmitter.prototype.on = EventEmitter.prototype.addListener = function (name, fn) {
    return addListener(this, name, fn, false);
  };
  EventEmitter.prototype.prependListener = function (name, fn) {
    return addListener(this, name, fn, true);
  };
  function onceWrap(emitter, name, fn) {
    var fired = false;
    function wrapper() {
      if (fired) return;
      fired = true;
      emitter.removeListener(name, wrapper);
      return fn.apply(emitter, arguments);
    }
    wrapper.listener = fn;
    return wrapper;
  }
  EventEmitter.prototype.once = function (name, fn) {
    if (typeof fn !== 'function') throw new TypeError('The "listener" argument must be of type function');
    return addListener(this, name, onceWrap(this, name, fn), false);
  };
  EventEmitter.prototype.prependOnceListener = function (name, fn) {
    if (typeof fn !== 'function') throw new TypeError('The "listener" argument must be of type function');
    return addListener(this, name, onceWrap(this, name, fn), true);
  };
  EventEmitter.prototype.off = EventEmitter.prototype.removeListener = function (name, fn) {
    var arr = this._events && this._events[name];
    if (!arr) return this;
    for (var i = arr.length - 1; i >= 0; i--) {
      if (arr[i] === fn || arr[i].listener === fn) {
        arr.splice(i, 1);
        if (this._events.removeListener) {
          this.emit('removeListener', name, fn.listener || fn);
        }
        break;
      }
    }
    if (!arr.length) { delete this._events[name]; this._eventsCount--; }
    return this;
  };
  EventEmitter.prototype.removeAllListeners = function (name) {
    if (!this._events) return this;
    if (name === undefined) {
      this._events = Object.create(null);
      this._eventsCount = 0;
    } else if (this._events[name]) {
      delete this._events[name];
      this._eventsCount--;
    }
    return this;
  };
  EventEmitter.prototype.emit = function (name) {
    var arr = this._events && this._events[name];
    var args = Array.prototype.slice.call(arguments, 1);
    if (name === 'error' && (!arr || !arr.length)) {
      var err = args[0];
      if (err instanceof Error) throw err;
      throw zhError('未处理的 error 事件: ' + String(err));
    }
    if (!arr || !arr.length) return false;
    var copy = arr.slice();
    for (var i = 0; i < copy.length; i++) copy[i].apply(this, args);
    return true;
  };
  EventEmitter.errorMonitor = Symbol('events.errorMonitor');
  EventEmitter.captureRejectionSymbol = Symbol('nodejs.rejection');
  EventEmitter.once = function (emitter, name, options) {
    return new Promise(function (resolve, reject) {
      function onEvent() { cleanup(); resolve(Array.prototype.slice.call(arguments)); }
      function onError(err) { cleanup(); reject(err); }
      function cleanup() {
        emitter.removeListener(name, onEvent);
        if (name !== 'error') emitter.removeListener('error', onError);
      }
      emitter.once(name, onEvent);
      if (name !== 'error') emitter.once('error', onError);
      if (options && options.signal) {
        var sig = options.signal;
        if (sig.aborted) { cleanup(); reject(sig.reason || zhError('操作已取消')); }
        else if (sig.addEventListener) sig.addEventListener('abort', function () {
          cleanup(); reject(sig.reason || zhError('操作已取消'));
        }, { once: true });
      }
    });
  };
  EventEmitter.on = function (emitter, name) {
    var queue = [], waiters = [], done = false, failure = null;
    function onEvent() {
      var item = Array.prototype.slice.call(arguments);
      if (waiters.length) waiters.shift().resolve({ value: item, done: false });
      else queue.push(item);
    }
    function onError(err) {
      failure = err; done = true;
      while (waiters.length) waiters.shift().reject(err);
    }
    emitter.on(name, onEvent);
    if (name !== 'error') emitter.once('error', onError);
    var iterator = {
      next: function () {
        if (queue.length) return Promise.resolve({ value: queue.shift(), done: false });
        if (failure) return Promise.reject(failure);
        if (done) return Promise.resolve({ value: undefined, done: true });
        return new Promise(function (resolve, reject) { waiters.push({ resolve: resolve, reject: reject }); });
      },
      return: function () {
        done = true;
        emitter.removeListener(name, onEvent);
        if (name !== 'error') emitter.removeListener('error', onError);
        while (waiters.length) waiters.shift().resolve({ value: undefined, done: true });
        return Promise.resolve({ value: undefined, done: true });
      },
      throw: function (err) { return iterator.return().then(function () { throw err; }); }
    };
    iterator[Symbol.asyncIterator] = function () { return iterator; };
    return iterator;
  };
  EventEmitter.listenerCount = function (emitter, name) { return emitter.listenerCount(name); };
  EventEmitter.getEventListeners = function (emitter, name) { return emitter.listeners(name); };
  EventEmitter.setMaxListeners = function (n) {
    for (var i = 1; i < arguments.length; i++) arguments[i].setMaxListeners(n);
  };
  EventEmitter.init = function () { EventEmitter.call(this); };
  EventEmitter.EventEmitter = EventEmitter;
  EventEmitter.default = EventEmitter;

  /* ---------- timers (virtual clock, bounded) ---------- */
  var timerSeq = 1;
  var timers = new Map();
  var virtualNow = 0;
  var timerFirings = 0;
  var timerPumpScheduled = false;
  var TIMER_MAX_DELAY = 5000;      /* longer timers never fire within one eval */
  var TIMER_MAX_FIRINGS = 10000;
  var INTERVAL_MAX_FIRINGS = 20;
  function Timer(id) { this._id = id; this._refed = true; }
  Timer.prototype.ref = function () { this._refed = true; return this; };
  Timer.prototype.unref = function () { this._refed = false; return this; };
  Timer.prototype.hasRef = function () { return this._refed; };
  Timer.prototype.refresh = function () {
    var t = timers.get(this._id);
    if (t) { t.fireAt = virtualNow + t.delay; scheduleTimerPump(); }
    return this;
  };
  Timer.prototype[Symbol.toPrimitive] = function () { return this._id; };
  function scheduleTimerPump() {
    if (timerPumpScheduled) return;
    timerPumpScheduled = true;
    Promise.resolve().then(pumpTimers);
  }
  function pumpTimers() {
    timerPumpScheduled = false;
    var due = null;
    timers.forEach(function (t) {
      if (t.delay <= TIMER_MAX_DELAY && (!due || t.fireAt < due.fireAt)) due = t;
    });
    if (!due || timerFirings >= TIMER_MAX_FIRINGS) return;
    if (due.fireAt > virtualNow) virtualNow = due.fireAt;
    var batch = [];
    timers.forEach(function (t) {
      if (t.delay <= TIMER_MAX_DELAY && t.fireAt <= virtualNow) batch.push(t);
    });
    batch.sort(function (a, b) { return a.fireAt - b.fireAt || a.id - b.id; });
    for (var i = 0; i < batch.length; i++) {
      var t = batch[i];
      if (!timers.has(t.id)) continue;
      if (t.interval) {
        t.firings++;
        if (t.firings >= INTERVAL_MAX_FIRINGS) timers.delete(t.id);
        else t.fireAt = virtualNow + Math.max(1, t.delay);
      } else timers.delete(t.id);
      timerFirings++;
      t.fn.apply(null, t.args);
    }
    var more = false;
    timers.forEach(function (t) { if (t.delay <= TIMER_MAX_DELAY) more = true; });
    if (more) scheduleTimerPump();
  }
  function setTimeoutShim(fn, delay) {
    if (typeof fn !== 'function') throw new TypeError('The "callback" argument must be of type function');
    var id = timerSeq++;
    var d = Math.max(0, Number(delay) || 0);
    timers.set(id, { id: id, fn: fn, args: Array.prototype.slice.call(arguments, 2),
                     delay: d, interval: false, fireAt: virtualNow + d, firings: 0 });
    scheduleTimerPump();
    return new Timer(id);
  }
  function setIntervalShim(fn, delay) {
    if (typeof fn !== 'function') throw new TypeError('The "callback" argument must be of type function');
    var id = timerSeq++;
    var d = Math.max(1, Number(delay) || 0);
    timers.set(id, { id: id, fn: fn, args: Array.prototype.slice.call(arguments, 2),
                     delay: d, interval: true, fireAt: virtualNow + d, firings: 0 });
    scheduleTimerPump();
    return new Timer(id);
  }
  function clearTimerShim(timer) {
    if (timer == null) return;
    var id = typeof timer === 'object' ? timer._id : timer;
    timers.delete(id);
  }
  var immediateSeq = 1;
  var immediates = new Map();
  function setImmediateShim(fn) {
    if (typeof fn !== 'function') throw new TypeError('The "callback" argument must be of type function');
    var id = immediateSeq++;
    var args = Array.prototype.slice.call(arguments, 1);
    var handle = new Timer(-id);
    immediates.set(id, handle);
    Promise.resolve().then(function () {
      if (!immediates.has(id)) return;
      immediates.delete(id);
      fn.apply(null, args);
    });
    return handle;
  }
  function clearImmediateShim(handle) {
    if (handle && typeof handle === 'object') immediates.delete(-handle._id);
  }
  G.setTimeout = setTimeoutShim;
  G.clearTimeout = clearTimerShim;
  G.setInterval = setIntervalShim;
  G.clearInterval = clearTimerShim;
  G.setImmediate = setImmediateShim;
  G.clearImmediate = clearImmediateShim;

  /* ---------- process / console / misc globals ---------- */
  var procEmitter = new EventEmitter();
  var proc = isObj(G.process) ? G.process : {};
  G.process = proc;
  /* axios kindOf(process) === 'process' gates its http adapter */
  try {
    Object.defineProperty(proc, Symbol.toStringTag, { value: 'process' });
  } catch (e) {}
  if (!isObj(proc.env)) proc.env = {};
  proc.argv = ['node', '/index.js'];
  proc.execPath = '/usr/local/bin/node';
  proc.version = 'v20.11.0';
  proc.versions = { node: '20.11.0', v8: '11.8.172.17', uv: '1.46.0', modules: '115' };
  proc.platform = proc.platform || 'android';
  proc.arch = 'arm64';
  proc.pid = 1;
  proc.ppid = 0;
  proc.title = 'node';
  proc.cwd = function () { return '/'; };
  proc.chdir = function () {};
  proc.uptime = function () { return virtualNow / 1000; };
  proc.memoryUsage = function () {
    return { rss: 0, heapTotal: 0, heapUsed: 0, external: 0, arrayBuffers: 0 };
  };
  proc.cpuUsage = function () { return { user: 0, system: 0 }; };
  proc.hrtime = function (prev) {
    var ms = Date.now();
    var sec = Math.floor(ms / 1000), nsec = (ms % 1000) * 1000000;
    if (prev) {
      sec -= prev[0]; nsec -= prev[1];
      if (nsec < 0) { sec--; nsec += 1000000000; }
    }
    return [sec, nsec];
  };
  proc.hrtime.bigint = function () { return BigInt(Date.now()) * 1000000n; };
  proc.nextTick = function (fn) {
    var args = Array.prototype.slice.call(arguments, 1);
    Promise.resolve().then(function () { fn.apply(null, args); });
  };
  proc.exit = function () {};
  proc.abort = notImpl('process.abort');
  proc.kill = notImpl('process.kill');
  proc.binding = notImpl('process.binding');
  proc.dlopen = notImpl('process.dlopen');
  proc.config = {};
  proc.release = { name: 'node' };
  proc.features = {};
  proc.report = { writeReport: notImpl('process.report.writeReport') };
  ['on', 'once', 'off', 'removeListener', 'removeAllListeners', 'emit',
   'listeners', 'listenerCount', 'setMaxListeners'].forEach(function (m) {
    proc[m] = function () { return procEmitter[m].apply(procEmitter, arguments); };
  });
  function stdStream(isTTY) {
    var s = new EventEmitter();
    s.isTTY = !!isTTY;
    s.write = function (chunk, enc, cb) {
      if (typeof enc === 'function') cb = enc;
      if (cb) Promise.resolve().then(cb);
      return true;
    };
    s.end = function (cb) { if (typeof cb === 'function') Promise.resolve().then(cb); };
    s.cork = noop; s.uncork = noop;
    s.setEncoding = function () { return s; };
    s.resume = function () { return s; };
    s.pause = function () { return s; };
    return s;
  }
  proc.stdout = stdStream(false);
  proc.stderr = stdStream(false);
  proc.stdin = stdStream(false);
  proc.stdin.readable = false;

  if (!isObj(G.console)) G.console = {};
  ['log', 'error', 'warn', 'info', 'debug', 'trace', 'dir', 'table',
   'time', 'timeEnd', 'timeLog', 'count', 'countReset', 'group',
   'groupEnd', 'groupCollapsed', 'assert', 'clear', 'profile',
   'profileEnd', 'timeStamp'].forEach(function (m) {
    if (typeof G.console[m] !== 'function') G.console[m] = noop;
  });
  if (typeof G.console.Console !== 'function') {
    G.console.Console = function () { return G.console; };
  }

  G.global = G;
  if (typeof G.__filename === 'undefined') G.__filename = '/index.js';
  if (typeof G.__dirname === 'undefined') G.__dirname = '/';
  if (!isObj(G.module)) {
    G.module = { exports: {}, filename: '/index.js', id: '/index.js',
                 loaded: false, children: [], paths: [] };
  }
  if (typeof G.exports === 'undefined') G.exports = G.module.exports;
  if (typeof G.atob !== 'function') {
    G.atob = function (s) { return bytesToString(b64Decode(String(s)), 'latin1'); };
  }
  if (typeof G.btoa !== 'function') {
    G.btoa = function (s) { return b64Encode(stringToBytes(String(s), 'latin1'), false); };
  }
  var perfStart = Date.now();
  if (!isObj(G.performance) || typeof G.performance.now !== 'function') {
    G.performance = {
      now: function () { return Date.now() - perfStart; },
      timeOrigin: perfStart,
      mark: noop, measure: noop, clearMarks: noop, clearMeasures: noop,
      getEntries: function () { return []; },
      getEntriesByName: function () { return []; },
      getEntriesByType: function () { return []; },
      toJSON: function () { return { timeOrigin: perfStart }; }
    };
  }
  if (typeof G.structuredClone !== 'function') {
    G.structuredClone = function clone(v, seen) {
      if (v === null || typeof v !== 'object') {
        if (typeof v === 'function' || typeof v === 'symbol') {
          throw zhError('structuredClone 不支持函数/符号');
        }
        return v;
      }
      seen = seen || new Map();
      if (seen.has(v)) return seen.get(v);
      var out;
      if (v instanceof Date) return new Date(v.getTime());
      if (v instanceof RegExp) return new RegExp(v.source, v.flags);
      if (ArrayBuffer.isView(v)) return new v.constructor(v);
      if (v instanceof ArrayBuffer) return v.slice(0);
      if (v instanceof Map) {
        out = new Map(); seen.set(v, out);
        v.forEach(function (val, k) { out.set(clone(k, seen), clone(val, seen)); });
        return out;
      }
      if (v instanceof Set) {
        out = new Set(); seen.set(v, out);
        v.forEach(function (val) { out.add(clone(val, seen)); });
        return out;
      }
      out = Array.isArray(v) ? [] : {};
      seen.set(v, out);
      Object.keys(v).forEach(function (k) { out[k] = clone(v[k], seen); });
      return out;
    };
  }
  if (typeof G.Event !== 'function') {
    G.Event = function Event(type, options) {
      this.type = String(type);
      this.bubbles = !!(options && options.bubbles);
      this.cancelable = !!(options && options.cancelable);
      this.defaultPrevented = false;
      this.target = null;
      this.currentTarget = null;
      this.timeStamp = Date.now();
    };
    G.Event.prototype.preventDefault = function () { this.defaultPrevented = true; };
    G.Event.prototype.stopPropagation = noop;
    G.Event.prototype.stopImmediatePropagation = noop;
  }
  if (typeof G.CustomEvent !== 'function') {
    G.CustomEvent = function CustomEvent(type, options) {
      G.Event.call(this, type, options);
      this.detail = options ? options.detail : null;
    };
    G.CustomEvent.prototype = Object.create(G.Event.prototype);
  }
  if (typeof G.EventTarget !== 'function') {
    G.EventTarget = function EventTarget() { this._listeners = Object.create(null); };
    G.EventTarget.prototype.addEventListener = function (type, fn, options) {
      if (typeof fn !== 'function') return;
      var arr = this._listeners[type] || (this._listeners[type] = []);
      arr.push({ fn: fn, once: !!(options && options.once) });
    };
    G.EventTarget.prototype.removeEventListener = function (type, fn) {
      var arr = this._listeners[type];
      if (arr) this._listeners[type] = arr.filter(function (e) { return e.fn !== fn; });
    };
    G.EventTarget.prototype.dispatchEvent = function (event) {
      event.target = this;
      event.currentTarget = this;
      var arr = (this._listeners[event.type] || []).slice();
      for (var i = 0; i < arr.length; i++) {
        arr[i].fn.call(this, event);
        if (arr[i].once) this.removeEventListener(event.type, arr[i].fn);
      }
      return !event.defaultPrevented;
    };
  }
  if (typeof G.AbortSignal !== 'function') {
    function AbortSignalShim() {
      G.EventTarget.call(this);
      this.aborted = false;
      this.reason = undefined;
      this.onabort = null;
    }
    AbortSignalShim.prototype = Object.create(G.EventTarget.prototype);
    AbortSignalShim.prototype.throwIfAborted = function () {
      if (this.aborted) throw this.reason || zhError('操作已取消');
    };
    AbortSignalShim.abort = function (reason) {
      var s = new AbortSignalShim();
      s.aborted = true;
      s.reason = reason || zhError('操作已取消');
      return s;
    };
    AbortSignalShim.timeout = function (ms) {
      var s = new AbortSignalShim();
      setTimeoutShim(function () {
        s.aborted = true;
        s.reason = zhError('操作超时');
        var ev = new G.Event('abort');
        s.dispatchEvent(ev);
        if (s.onabort) s.onabort(ev);
      }, ms);
      return s;
    };
    G.AbortSignal = AbortSignalShim;
    G.AbortController = function AbortController() { this.signal = new AbortSignalShim(); };
    G.AbortController.prototype.abort = function (reason) {
      if (this.signal.aborted) return;
      this.signal.aborted = true;
      this.signal.reason = reason || zhError('操作已取消');
      var ev = new G.Event('abort');
      this.signal.dispatchEvent(ev);
      if (this.signal.onabort) this.signal.onabort(ev);
    };
  }
  if (typeof G.crypto === 'undefined' || !G.crypto) G.crypto = {};
  if (typeof G.crypto.getRandomValues !== 'function') {
    G.crypto.getRandomValues = function (arr) {
      for (var i = 0; i < arr.length; i++) {
        arr[i] = Math.floor(Math.random() * 256);
      }
      return arr;
    };
  }
  if (typeof G.crypto.randomUUID !== 'function') {
    G.crypto.randomUUID = function () {
      return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function (c) {
        var r = Math.random() * 16 | 0;
        return (c === 'x' ? r : ((r & 3) | 8)).toString(16);
      });
    };
  }
  if (!G.crypto.subtle) {
    G.crypto.subtle = {
      digest: function () { return Promise.reject(zhError('当前引擎不支持 WebCrypto subtle')); },
      importKey: function () { return Promise.reject(zhError('当前引擎不支持 WebCrypto subtle')); },
      sign: function () { return Promise.reject(zhError('当前引擎不支持 WebCrypto subtle')); },
      verify: function () { return Promise.reject(zhError('当前引擎不支持 WebCrypto subtle')); },
      encrypt: function () { return Promise.reject(zhError('当前引擎不支持 WebCrypto subtle')); },
      decrypt: function () { return Promise.reject(zhError('当前引擎不支持 WebCrypto subtle')); }
    };
  }
  if (!isObj(G.navigator)) G.navigator = {};
  if (!G.navigator.userAgent) G.navigator.userAgent = 'okhttp/4.12';
  if (!G.navigator.language) G.navigator.language = 'zh-CN';
  if (!G.navigator.languages) G.navigator.languages = ['zh-CN'];
  if (!G.navigator.hardwareConcurrency) G.navigator.hardwareConcurrency = 4;
  if (!G.navigator.platform) G.navigator.platform = 'android';
  if (typeof G.sessionStorage === 'undefined' && isObj(G.localStorage)) {
    var smem = {};
    G.sessionStorage = {
      getItem: function (k) { return Object.prototype.hasOwnProperty.call(smem, k) ? smem[k] : null; },
      setItem: function (k, v) { smem[k] = String(v); },
      removeItem: function (k) { delete smem[k]; },
      clear: function () { smem = {}; }
    };
  }
  if (typeof G.addEventListener !== 'function') {
    var globalListeners = Object.create(null);
    G.addEventListener = function (type, fn) {
      (globalListeners[type] || (globalListeners[type] = [])).push(fn);
    };
    G.removeEventListener = function (type, fn) {
      var arr = globalListeners[type];
      if (arr) globalListeners[type] = arr.filter(function (f) { return f !== fn; });
    };
    G.dispatchEvent = function (event) {
      (globalListeners[event.type] || []).slice().forEach(function (f) { f.call(G, event); });
      return true;
    };
  }

  /* ---------- util ---------- */
  function inspectValue(v, depth, seen) {
    if (v === null) return 'null';
    if (v === undefined) return 'undefined';
    var t = typeof v;
    if (t === 'string') return "'" + v.replace(/'/g, "\\'") + "'";
    if (t === 'number' || t === 'boolean' || t === 'bigint') return String(v) + (t === 'bigint' ? 'n' : '');
    if (t === 'symbol') return String(v);
    if (t === 'function') return '[Function' + (v.name ? ': ' + v.name : ' (anonymous)') + ']';
    if (v instanceof Date) return v.toISOString();
    if (v instanceof RegExp) return String(v);
    if (v instanceof Error) return v.stack || (v.name + ': ' + v.message);
    if (NodeBuffer.isBuffer(v)) {
      var hex = Array.prototype.slice.call(v, 0, 50)
        .map(function (b) { return ('0' + b.toString(16)).slice(-2); }).join(' ');
      return '<Buffer ' + hex + (v.length > 50 ? ' ... ' + (v.length - 50) + ' more bytes' : '') + '>';
    }
    if (ArrayBuffer.isView(v)) {
      return v.constructor.name + ' [ ' + Array.prototype.slice.call(v, 0, 20).join(', ') +
        (v.length > 20 ? ', ...' : '') + ' ]';
    }
    if (v instanceof ArrayBuffer) return 'ArrayBuffer { byteLength: ' + v.byteLength + ' }';
    seen = seen || [];
    if (seen.indexOf(v) >= 0) return '[Circular]';
    if (depth < 0) return Array.isArray(v) ? '[Array]' : '[Object]';
    seen.push(v);
    var out;
    if (Array.isArray(v)) {
      out = '[ ' + v.slice(0, 100).map(function (x) {
        return inspectValue(x, depth - 1, seen);
      }).join(', ') + (v.length > 100 ? ', ... ' + (v.length - 100) + ' more items' : '') + ' ]';
    } else if (v instanceof Map) {
      var parts = [];
      v.forEach(function (val, k) {
        parts.push(inspectValue(k, depth - 1, seen) + ' => ' + inspectValue(val, depth - 1, seen));
      });
      out = 'Map(' + v.size + ') { ' + parts.join(', ') + ' }';
    } else if (v instanceof Set) {
      var sp = [];
      v.forEach(function (val) { sp.push(inspectValue(val, depth - 1, seen)); });
      out = 'Set(' + v.size + ') { ' + sp.join(', ') + ' }';
    } else {
      var keys = Object.keys(v);
      var ctor = v.constructor && v.constructor.name && v.constructor.name !== 'Object'
        ? v.constructor.name + ' ' : '';
      out = ctor + '{ ' + keys.slice(0, 50).map(function (k) {
        var val;
        try { val = v[k]; } catch (e) { val = '[Thrown]'; }
        var key = /^[A-Za-z_$][A-Za-z0-9_$]*$/.test(k) ? k : inspectValue(k, 0, seen);
        return key + ': ' + inspectValue(val, depth - 1, seen);
      }).join(', ') + (keys.length > 50 ? ', ...' : '') + ' }';
    }
    seen.pop();
    return out;
  }
  function utilInspect(v, options) {
    var depth = 2;
    if (typeof options === 'object' && options && options.depth !== undefined) {
      depth = options.depth === null ? 10 : options.depth;
    }
    if (v && typeof v === 'object' && typeof v[Symbol.for('nodejs.util.inspect.custom')] === 'function') {
      try { return String(v[Symbol.for('nodejs.util.inspect.custom')](depth, options || {}, utilInspect)); }
      catch (e) { /* fall through */ }
    }
    return inspectValue(v, depth, []);
  }
  utilInspect.custom = Symbol.for('nodejs.util.inspect.custom');
  utilInspect.colors = {};
  utilInspect.styles = {};
  function utilFormat() {
    var args = Array.prototype.slice.call(arguments);
    if (!args.length) return '';
    if (typeof args[0] !== 'string') {
      return args.map(function (a) {
        return typeof a === 'string' ? a : utilInspect(a);
      }).join(' ');
    }
    var i = 1;
    var out = args[0].replace(/%[sdifjoOc%]/g, function (m) {
      if (m === '%%') return '%';
      if (i >= args.length) return m;
      var v = args[i++];
      switch (m) {
        case '%s':
          if (typeof v === 'object' && v !== null) return utilInspect(v, { depth: 0 });
          return String(v);
        case '%d': return String(Number(v));
        case '%i': return String(parseInt(v, 10));
        case '%f': return String(parseFloat(v));
        case '%j':
          try { return JSON.stringify(v); } catch (e) { return '[Circular]'; }
        case '%o': return utilInspect(v, { depth: 4 });
        case '%O': return utilInspect(v);
        case '%c': return '';
      }
      return m;
    });
    while (i < args.length) {
      var a = args[i++];
      out += ' ' + (typeof a === 'string' ? a : utilInspect(a));
    }
    return out;
  }
  var promisifyCustom = Symbol.for('nodejs.util.promisify.custom');
  function utilPromisify(fn) {
    if (typeof fn !== 'function') throw new TypeError('The "original" argument must be of type function');
    if (fn[promisifyCustom]) return fn[promisifyCustom];
    function promisified() {
      var self = this;
      var args = Array.prototype.slice.call(arguments);
      return new Promise(function (resolve, reject) {
        args.push(function (err, value) {
          if (err) reject(err);
          else if (arguments.length > 2) resolve(Array.prototype.slice.call(arguments, 1));
          else resolve(value);
        });
        fn.apply(self, args);
      });
    }
    promisified[promisifyCustom] = promisified;
    return promisified;
  }
  utilPromisify.custom = promisifyCustom;
  var utilTypes = {
    isPromise: function (v) { return !!v && typeof v.then === 'function'; },
    isDate: function (v) { return v instanceof Date; },
    isRegExp: function (v) { return v instanceof RegExp; },
    isNativeError: function (v) { return v instanceof Error; },
    isMap: function (v) { return v instanceof Map; },
    isSet: function (v) { return v instanceof Set; },
    isWeakMap: function (v) { return v instanceof WeakMap; },
    isWeakSet: function (v) { return v instanceof WeakSet; },
    isArrayBuffer: function (v) { return v instanceof ArrayBuffer; },
    isAnyArrayBuffer: function (v) { return v instanceof ArrayBuffer; },
    isTypedArray: function (v) { return ArrayBuffer.isView(v) && !(v instanceof DataView); },
    isUint8Array: function (v) { return v instanceof Uint8Array; },
    isDataView: function (v) { return v instanceof DataView; },
    isArgumentsObject: function (v) {
      return !!v && typeof v === 'object' && Object.prototype.toString.call(v) === '[object Arguments]';
    },
    isBoxedPrimitive: function (v) {
      return v instanceof String || v instanceof Number || v instanceof Boolean;
    },
    isNumberObject: function (v) { return v instanceof Number; },
    isStringObject: function (v) { return v instanceof String; },
    isBooleanObject: function (v) { return v instanceof Boolean; },
    isSymbolObject: function () { return false; },
    isBigIntObject: function () { return false; },
    isProxy: function () { return false; },
    isGeneratorFunction: function (v) {
      return typeof v === 'function' && v.constructor && v.constructor.name === 'GeneratorFunction';
    },
    isAsyncFunction: function (v) {
      return typeof v === 'function' && v.constructor && v.constructor.name === 'AsyncFunction';
    },
    isGeneratorObject: function (v) { return !!v && typeof v.next === 'function' && typeof v.throw === 'function'; },
    isModuleNamespaceObject: function () { return false; },
    isCryptoKey: function () { return false; },
    isKeyObject: function () { return false; },
    isExternal: function () { return false; }
  };
  var utilModule = {
    format: utilFormat,
    formatWithOptions: function (options) {
      return utilFormat.apply(null, Array.prototype.slice.call(arguments, 1));
    },
    inspect: utilInspect,
    inherits: function (ctor, superCtor) {
      if (!ctor || !superCtor) throw new TypeError('The "superCtor" argument must be of type function');
      ctor.super_ = superCtor;
      Object.setPrototypeOf(ctor.prototype, superCtor.prototype);
      Object.setPrototypeOf(ctor, superCtor);
    },
    deprecate: function (fn) { return fn; },
    promisify: utilPromisify,
    callbackify: function (fn) {
      return function () {
        var args = Array.prototype.slice.call(arguments);
        var cb = args.pop();
        var self = this;
        Promise.resolve().then(function () { return fn.apply(self, args); })
          .then(function (v) { cb(null, v); }, function (e) { cb(e); });
      };
    },
    debuglog: function () { var f = noop; f.enabled = false; return f; },
    debug: function () { var f = noop; f.enabled = false; return f; },
    types: utilTypes,
    TextEncoder: NodeTextEncoder,
    TextDecoder: NodeTextDecoder,
    isArray: Array.isArray,
    isBoolean: function (v) { return typeof v === 'boolean'; },
    isBuffer: function (v) { return NodeBuffer.isBuffer(v); },
    isDate: utilTypes.isDate,
    isError: function (v) { return v instanceof Error; },
    isFunction: function (v) { return typeof v === 'function'; },
    isNull: function (v) { return v === null; },
    isNullOrUndefined: function (v) { return v == null; },
    isNumber: function (v) { return typeof v === 'number'; },
    isObject: function (v) { return v !== null && typeof v === 'object'; },
    isPrimitive: function (v) { return v === null || (typeof v !== 'object' && typeof v !== 'function'); },
    isRegExp: utilTypes.isRegExp,
    isString: function (v) { return typeof v === 'string'; },
    isSymbol: function (v) { return typeof v === 'symbol'; },
    isUndefined: function (v) { return v === undefined; },
    log: function () {},
    parseArgs: notImpl('util.parseArgs'),
    stripVTControlCharacters: function (s) {
      return String(s).replace(/\u001b\[[0-9;]*m/g, '');
    },
    styleText: function (format, text) { return String(text); },
    getCallSites: notImpl('util.getCallSites'),
    transferableAbortSignal: function (s) { return s; },
    transferableAbortController: function (c) { return c; },
    aborted: function (signal) {
      return new Promise(function (resolve) {
        if (signal.aborted) resolve();
        else if (signal.addEventListener) signal.addEventListener('abort', resolve, { once: true });
      });
    },
    _extend: function (target, source) { return Object.assign(target, source); }
  };
  utilModule.default = utilModule;

  /* ---------- assert ---------- */
  function AssertionError(options) {
    var msg = options && options.message;
    Error.call(this, msg || 'Assertion failed');
    this.name = 'AssertionError';
    this.message = msg || 'Assertion failed';
    this.actual = options && options.actual;
    this.expected = options && options.expected;
    this.operator = options && options.operator;
    this.code = 'ERR_ASSERTION';
    if (Error.captureStackTrace) Error.captureStackTrace(this, AssertionError);
  }
  AssertionError.prototype = Object.create(Error.prototype);
  AssertionError.prototype.constructor = AssertionError;
  function deepEq(a, b, strict, seen) {
    if (strict ? Object.is(a, b) : a == b) return true;
    if (typeof a !== 'object' || typeof b !== 'object' || !a || !b) return false;
    if (a instanceof Date && b instanceof Date) return a.getTime() === b.getTime();
    if (a instanceof RegExp && b instanceof RegExp) return String(a) === String(b);
    if (NodeBuffer.isBuffer(a) || NodeBuffer.isBuffer(b)) {
      return NodeBuffer.isBuffer(a) && NodeBuffer.isBuffer(b) && a.equals(b);
    }
    if (ArrayBuffer.isView(a) && ArrayBuffer.isView(b)) {
      if (a.length !== b.length) return false;
      for (var i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
      return true;
    }
    seen = seen || [];
    if (seen.indexOf(a) >= 0) return true;
    seen.push(a);
    if (a instanceof Map && b instanceof Map) {
      if (a.size !== b.size) return false;
      var ok = true;
      a.forEach(function (v, k) { if (!b.has(k) || !deepEq(v, b.get(k), strict, seen)) ok = false; });
      return ok;
    }
    if (a instanceof Set && b instanceof Set) {
      if (a.size !== b.size) return false;
      var ok2 = true;
      a.forEach(function (v) { if (!b.has(v)) ok2 = false; });
      return ok2;
    }
    var ka = Object.keys(a), kb = Object.keys(b);
    if (ka.length !== kb.length) return false;
    return ka.every(function (k) {
      return Object.prototype.hasOwnProperty.call(b, k) && deepEq(a[k], b[k], strict, seen);
    });
  }
  function makeAssert(strict) {
    function assert(value, message) {
      if (!value) throw new AssertionError({ message: message, actual: value,
        expected: true, operator: '==' });
    }
    assert.AssertionError = AssertionError;
    assert.ok = assert;
    assert.fail = function (message) {
      throw new AssertionError({ message: typeof message === 'string' ? message : 'Failed' });
    };
    assert.equal = function (a, b, m) {
      if (strict ? !Object.is(a, b) : a != b) {
        throw new AssertionError({ message: m, actual: a, expected: b, operator: strict ? 'strictEqual' : '==' });
      }
    };
    assert.notEqual = function (a, b, m) {
      if (strict ? Object.is(a, b) : a == b) {
        throw new AssertionError({ message: m, actual: a, expected: b, operator: '!=' });
      }
    };
    assert.strictEqual = function (a, b, m) {
      if (!Object.is(a, b)) throw new AssertionError({ message: m, actual: a, expected: b, operator: 'strictEqual' });
    };
    assert.notStrictEqual = function (a, b, m) {
      if (Object.is(a, b)) throw new AssertionError({ message: m, actual: a, expected: b, operator: 'notStrictEqual' });
    };
    assert.deepEqual = function (a, b, m) {
      if (!deepEq(a, b, strict)) throw new AssertionError({ message: m, actual: a, expected: b, operator: 'deepEqual' });
    };
    assert.deepStrictEqual = function (a, b, m) {
      if (!deepEq(a, b, true)) throw new AssertionError({ message: m, actual: a, expected: b, operator: 'deepStrictEqual' });
    };
    assert.notDeepEqual = function (a, b, m) {
      if (deepEq(a, b, strict)) throw new AssertionError({ message: m, actual: a, expected: b, operator: 'notDeepEqual' });
    };
    assert.notDeepStrictEqual = function (a, b, m) {
      if (deepEq(a, b, true)) throw new AssertionError({ message: m, actual: a, expected: b, operator: 'notDeepStrictEqual' });
    };
    assert.throws = function (fn, error, m) {
      var threw = false, caught;
      try { fn(); } catch (e) { threw = true; caught = e; }
      if (!threw) throw new AssertionError({ message: m || 'Missing expected exception' });
      if (error) {
        var match = false;
        if (error instanceof RegExp) match = error.test(String(caught && caught.message || caught));
        else if (typeof error === 'function') match = caught instanceof error;
        else if (typeof error === 'object') {
          match = Object.keys(error).every(function (k) { return caught[k] === error[k]; });
        }
        if (!match) throw caught;
      }
      return true;
    };
    assert.doesNotThrow = function (fn, m) {
      try { fn(); } catch (e) {
        throw new AssertionError({ message: m || ('Got unwanted exception: ' + e.message) });
      }
    };
    assert.ifError = function (err) { if (err) throw err; };
    assert.match = function (str, re, m) {
      if (!re.test(String(str))) throw new AssertionError({ message: m, actual: str, expected: re, operator: 'match' });
    };
    assert.doesNotMatch = function (str, re, m) {
      if (re.test(String(str))) throw new AssertionError({ message: m, actual: str, expected: re, operator: 'doesNotMatch' });
    };
    assert.rejects = function (fn, error, m) {
      var p = typeof fn === 'function' ? Promise.resolve().then(fn) : Promise.resolve(fn);
      return p.then(function () {
        throw new AssertionError({ message: m || 'Missing expected rejection' });
      }, function () { return true; });
    };
    assert.doesNotReject = function (fn, m) {
      var p = typeof fn === 'function' ? Promise.resolve().then(fn) : Promise.resolve(fn);
      return p.then(function () { return true; }, function (e) {
        throw new AssertionError({ message: m || ('Got unwanted rejection: ' + e.message) });
      });
    };
    assert.strict = strict ? assert : makeAssert(true);
    return assert;
  }
  var assertModule = makeAssert(false);
  var assertStrictModule = makeAssert(true);

  /* ---------- path (posix + win32 basics) ---------- */
  function normalizePosix(p, allowAboveRoot) {
    var parts = p.split('/'), out = [];
    for (var i = 0; i < parts.length; i++) {
      var part = parts[i];
      if (!part || part === '.') continue;
      if (part === '..') {
        if (out.length && out[out.length - 1] !== '..') out.pop();
        else if (allowAboveRoot) out.push('..');
      } else out.push(part);
    }
    return out.join('/');
  }
  var pathPosix = {
    sep: '/', delimiter: ':',
    isAbsolute: function (p) { return String(p).charAt(0) === '/'; },
    normalize: function (p) {
      p = String(p);
      if (!p) return '.';
      var abs = p.charAt(0) === '/';
      var trailing = p.length > 1 && p.charAt(p.length - 1) === '/';
      var n = normalizePosix(p, !abs);
      if (!n && !abs) n = '.';
      if (n && trailing) n += '/';
      return (abs ? '/' : '') + n;
    },
    join: function () {
      var parts = Array.prototype.slice.call(arguments)
        .filter(function (p) { return typeof p === 'string' && p.length; });
      if (!parts.length) return '.';
      return pathPosix.normalize(parts.join('/'));
    },
    resolve: function () {
      var resolved = '', abs = false;
      for (var i = arguments.length - 1; i >= 0 && !abs; i--) {
        var p = arguments[i];
        if (typeof p !== 'string' || !p) continue;
        resolved = p + '/' + resolved;
        abs = p.charAt(0) === '/';
      }
      if (!abs) resolved = '/' + resolved;
      var n = normalizePosix(resolved, false);
      return '/' + n;
    },
    dirname: function (p) {
      p = String(p).replace(/\/+$/, '');
      var idx = p.lastIndexOf('/');
      if (idx < 0) return '.';
      if (idx === 0) return '/';
      return p.slice(0, idx);
    },
    basename: function (p, ext) {
      var base = String(p).replace(/\/+$/, '').split('/').pop() || '';
      if (ext && base.length > ext.length && base.slice(-ext.length) === ext) {
        base = base.slice(0, -ext.length);
      }
      return base;
    },
    extname: function (p) {
      var base = pathPosix.basename(p);
      var idx = base.lastIndexOf('.');
      return idx > 0 ? base.slice(idx) : '';
    },
    parse: function (p) {
      p = String(p);
      var root = p.charAt(0) === '/' ? '/' : '';
      var dir = pathPosix.dirname(p);
      var base = pathPosix.basename(p);
      var ext = pathPosix.extname(p);
      return { root: root, dir: dir === '.' ? '' : dir, base: base, ext: ext,
               name: ext ? base.slice(0, -ext.length) : base };
    },
    format: function (obj) {
      var dir = obj.dir || obj.root || '';
      var base = obj.base || ((obj.name || '') + (obj.ext || ''));
      if (!dir) return base;
      return dir.replace(/\/+$/, '') + '/' + base;
    },
    relative: function (from, to) {
      var f = pathPosix.resolve(from).split('/').filter(Boolean);
      var t = pathPosix.resolve(to).split('/').filter(Boolean);
      var i = 0;
      while (i < f.length && i < t.length && f[i] === t[i]) i++;
      var out = [];
      for (var j = i; j < f.length; j++) out.push('..');
      return out.concat(t.slice(i)).join('/');
    },
    toNamespacedPath: function (p) { return p; }
  };
  pathPosix.posix = pathPosix;
  var pathWin32 = Object.assign({}, pathPosix, {
    sep: '\\', delimiter: ';',
    isAbsolute: function (p) { return /^[a-zA-Z]:[\\/]/.test(String(p)) || String(p).charAt(0) === '\\'; },
    normalize: function (p) { return pathPosix.normalize(String(p).replace(/\\/g, '/')).replace(/\//g, '\\'); },
    join: function () {
      return pathPosix.join.apply(null, Array.prototype.map.call(arguments, function (p) {
        return String(p).replace(/\\/g, '/');
      })).replace(/\//g, '\\');
    },
    dirname: function (p) { return pathPosix.dirname(String(p).replace(/\\/g, '/')).replace(/\//g, '\\'); },
    basename: function (p, ext) { return pathPosix.basename(String(p).replace(/\\/g, '/'), ext); },
    extname: function (p) { return pathPosix.extname(String(p).replace(/\\/g, '/')); },
    resolve: function () {
      return pathPosix.resolve.apply(null, Array.prototype.map.call(arguments, function (p) {
        return String(p).replace(/\\/g, '/');
      })).replace(/\//g, '\\');
    },
    parse: function (p) {
      var parsed = pathPosix.parse(String(p).replace(/\\/g, '/'));
      parsed.dir = parsed.dir.replace(/\//g, '\\');
      return parsed;
    },
    format: function (obj) { return pathPosix.format(obj).replace(/\//g, '\\'); },
    relative: function (a, b) {
      return pathPosix.relative(String(a).replace(/\\/g, '/'), String(b).replace(/\\/g, '/'))
        .replace(/\//g, '\\');
    }
  });
  pathPosix.win32 = pathWin32;
  pathWin32.posix = pathPosix;
  pathWin32.win32 = pathWin32;
  var pathModule = pathPosix;

  /* ---------- os ---------- */
  var osModule = {
    platform: function () { return 'android'; },
    arch: function () { return 'arm64'; },
    type: function () { return 'Linux'; },
    release: function () { return '0.0.0'; },
    version: function () { return 'Linux'; },
    hostname: function () { return 'localhost'; },
    homedir: function () { return '/'; },
    tmpdir: function () { return '/tmp'; },
    endianness: function () { return 'LE'; },
    EOL: '\n',
    cpus: function () {
      return [{ model: 'unknown', speed: 0,
                times: { user: 0, nice: 0, sys: 0, idle: 0, irq: 0 } }];
    },
    availableParallelism: function () { return 4; },
    totalmem: function () { return 0; },
    freemem: function () { return 0; },
    uptime: function () { return virtualNow / 1000; },
    loadavg: function () { return [0, 0, 0]; },
    userInfo: function () {
      return { uid: 0, gid: 0, username: 'shell', homedir: '/', shell: null };
    },
    networkInterfaces: function () { return {}; },
    machine: function () { return 'arm64'; },
    constants: {
      signals: { SIGINT: 2, SIGTERM: 15, SIGKILL: 9, SIGHUP: 1 },
      errno: { ENOENT: 2, EACCES: 13, EEXIST: 17, ENOTDIR: 20, EISDIR: 21 },
      priority: { PRIORITY_NORMAL: 0 }
    },
    getPriority: function () { return 0; },
    setPriority: noop,
    devNull: '/dev/null'
  };
  osModule.default = osModule;

  /* ---------- querystring ---------- */
  var querystringModule = {
    escape: function (s) { return encodeURIComponent(String(s)); },
    unescape: function (s) {
      try { return decodeURIComponent(String(s).replace(/\+/g, ' ')); }
      catch (e) { return String(s); }
    },
    parse: function (str, sep, eq) {
      var out = Object.create(null);
      if (!str) return out;
      String(str).split(sep || '&').forEach(function (pair) {
        if (!pair) return;
        var idx = pair.indexOf(eq || '=');
        var k = querystringModule.unescape(idx >= 0 ? pair.slice(0, idx) : pair);
        var v = idx >= 0 ? querystringModule.unescape(pair.slice(idx + 1)) : '';
        if (out[k] === undefined) out[k] = v;
        else if (Array.isArray(out[k])) out[k].push(v);
        else out[k] = [out[k], v];
      });
      return out;
    },
    stringify: function (obj, sep, eq) {
      sep = sep || '&'; eq = eq || '=';
      var parts = [];
      Object.keys(obj || {}).forEach(function (k) {
        var v = obj[k];
        if (Array.isArray(v)) {
          v.forEach(function (item) {
            parts.push(querystringModule.escape(k) + eq + querystringModule.escape(item == null ? '' : item));
          });
        } else {
          parts.push(querystringModule.escape(k) + eq + querystringModule.escape(v == null ? '' : v));
        }
      });
      return parts.join(sep);
    },
    encode: null, decode: null
  };
  querystringModule.encode = querystringModule.stringify;
  querystringModule.decode = querystringModule.parse;

  /* ---------- URL / URLSearchParams ---------- */
  function NodeURLSearchParams(init, onChange) {
    this._pairs = [];
    this._onChange = onChange || null;
    var self = this;
    if (init === undefined || init === null || init === '') return;
    if (typeof init === 'string') {
      String(init).replace(/^\?/, '').split('&').forEach(function (pair) {
        if (!pair) return;
        var idx = pair.indexOf('=');
        var k = idx >= 0 ? pair.slice(0, idx) : pair;
        var v = idx >= 0 ? pair.slice(idx + 1) : '';
        self._pairs.push([querystringModule.unescape(k), querystringModule.unescape(v)]);
      });
    } else if (Array.isArray(init)) {
      init.forEach(function (pair) { self._pairs.push([String(pair[0]), String(pair[1])]); });
    } else if (init instanceof NodeURLSearchParams) {
      this._pairs = init._pairs.map(function (p) { return p.slice(); });
    } else if (typeof init === 'object') {
      Object.keys(init).forEach(function (k) { self._pairs.push([k, String(init[k])]); });
    }
  }
  NodeURLSearchParams.prototype._changed = function () { if (this._onChange) this._onChange(); };
  NodeURLSearchParams.prototype.get = function (k) {
    for (var i = 0; i < this._pairs.length; i++) if (this._pairs[i][0] === k) return this._pairs[i][1];
    return null;
  };
  NodeURLSearchParams.prototype.getAll = function (k) {
    return this._pairs.filter(function (p) { return p[0] === k; }).map(function (p) { return p[1]; });
  };
  NodeURLSearchParams.prototype.has = function (k, v) {
    return this._pairs.some(function (p) { return p[0] === k && (v === undefined || p[1] === v); });
  };
  NodeURLSearchParams.prototype.set = function (k, v) {
    var found = false, out = [];
    this._pairs.forEach(function (p) {
      if (p[0] === k) {
        if (!found) { out.push([k, String(v)]); found = true; }
      } else out.push(p);
    });
    if (!found) out.push([k, String(v)]);
    this._pairs = out;
    this._changed();
  };
  NodeURLSearchParams.prototype.append = function (k, v) {
    this._pairs.push([String(k), String(v)]);
    this._changed();
  };
  NodeURLSearchParams.prototype.delete = function (k, v) {
    this._pairs = this._pairs.filter(function (p) {
      return !(p[0] === k && (v === undefined || p[1] === v));
    });
    this._changed();
  };
  NodeURLSearchParams.prototype.sort = function () {
    this._pairs.sort(function (a, b) { return a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0; });
    this._changed();
  };
  NodeURLSearchParams.prototype.forEach = function (cb, thisArg) {
    var self = this;
    this._pairs.forEach(function (p) { cb.call(thisArg, p[1], p[0], self); });
  };
  NodeURLSearchParams.prototype.entries = function () {
    var pairs = this._pairs.map(function (p) { return p.slice(); }), i = 0;
    var it = { next: function () {
      return i < pairs.length ? { value: pairs[i++], done: false } : { value: undefined, done: true };
    } };
    it[Symbol.iterator] = function () { return it; };
    return it;
  };
  NodeURLSearchParams.prototype.keys = function () {
    var keys = this._pairs.map(function (p) { return p[0]; }), i = 0;
    var it = { next: function () {
      return i < keys.length ? { value: keys[i++], done: false } : { value: undefined, done: true };
    } };
    it[Symbol.iterator] = function () { return it; };
    return it;
  };
  NodeURLSearchParams.prototype.values = function () {
    var vals = this._pairs.map(function (p) { return p[1]; }), i = 0;
    var it = { next: function () {
      return i < vals.length ? { value: vals[i++], done: false } : { value: undefined, done: true };
    } };
    it[Symbol.iterator] = function () { return it; };
    return it;
  };
  NodeURLSearchParams.prototype[Symbol.iterator] = function () { return this.entries(); };
  Object.defineProperty(NodeURLSearchParams.prototype, 'size', {
    get: function () { return this._pairs.length; }
  });
  NodeURLSearchParams.prototype.toString = function () {
    return this._pairs.map(function (p) {
      return querystringModule.escape(p[0]).replace(/%20/g, '+') + '=' +
             querystringModule.escape(p[1]).replace(/%20/g, '+');
    }).join('&');
  };

  function resolveRelative(url, base) {
    var b = new NodeURL(String(base));
    if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(url)) return url;
    if (url.indexOf('//') === 0) return b.protocol + url;
    if (url.charAt(0) === '/') return b.origin + url;
    if (url.charAt(0) === '?') return b.origin + b.pathname + url;
    if (url.charAt(0) === '#') return b.origin + b.pathname + b.search + url;
    if (!url) return b.href;
    var dir = b.pathname.replace(/[^/]*$/, '');
    return b.origin + pathPosix.normalize(dir + url);
  }
  function NodeURL(url, base) {
    var full = String(url);
    if (base !== undefined && base !== null && base !== '') {
      full = resolveRelative(full, base);
    }
    var m = /^([a-zA-Z][a-zA-Z0-9+.-]*:)(\/\/([^\/?#]*))?([^?#]*)(\?[^#]*)?(#.*)?$/.exec(full);
    if (!m) throw new TypeError('Invalid URL: ' + full);
    this.protocol = m[1].toLowerCase();
    var authority = m[3] || '';
    var at = authority.lastIndexOf('@');
    var userinfo = at >= 0 ? authority.slice(0, at) : '';
    var hostport = at >= 0 ? authority.slice(at + 1) : authority;
    this.username = userinfo ? userinfo.split(':')[0] : '';
    this.password = userinfo && userinfo.indexOf(':') >= 0 ? userinfo.slice(userinfo.indexOf(':') + 1) : '';
    if (hostport.charAt(0) === '[') {
      var close = hostport.indexOf(']');
      this.hostname = hostport.slice(0, close + 1).toLowerCase();
      this.port = hostport.charAt(close + 1) === ':' ? hostport.slice(close + 2) : '';
    } else {
      var colon = hostport.lastIndexOf(':');
      if (colon >= 0 && /^\d*$/.test(hostport.slice(colon + 1))) {
        this.hostname = hostport.slice(0, colon).toLowerCase();
        this.port = hostport.slice(colon + 1);
      } else {
        this.hostname = hostport.toLowerCase();
        this.port = '';
      }
    }
    var defaultPorts = { 'http:': '80', 'https:': '443', 'ws:': '80', 'wss:': '443', 'ftp:': '21' };
    if (defaultPorts[this.protocol] === this.port) this.port = '';
    this.host = this.hostname + (this.port ? ':' + this.port : '');
    this.pathname = m[4] || (authority ? '/' : '');
    this.search = m[5] || '';
    this.hash = m[6] || '';
    var self = this;
    this.searchParams = new NodeURLSearchParams(this.search, function () {
      var q = self.searchParams.toString();
      self.search = q ? '?' + q : '';
    });
    this.origin = ['http:', 'https:', 'ws:', 'wss:', 'ftp:'].indexOf(this.protocol) >= 0
      ? this.protocol + '//' + this.host : 'null';
  }
  Object.defineProperty(NodeURL.prototype, 'href', {
    get: function () {
      var auth = this.username
        ? this.username + (this.password ? ':' + this.password : '') + '@' : '';
      var authority = this.host || auth ? '//' + auth + this.host : '';
      return this.protocol + authority + this.pathname + this.search + this.hash;
    },
    set: function (v) {
      var u = new NodeURL(String(v));
      var self = this;
      ['protocol', 'username', 'password', 'host', 'hostname', 'port',
       'pathname', 'search', 'hash', 'origin'].forEach(function (k) { self[k] = u[k]; });
      this.searchParams = u.searchParams;
    }
  });
  NodeURL.prototype.toString = function () { return this.href; };
  NodeURL.prototype.toJSON = function () { return this.href; };
  NodeURL.createObjectURL = notImpl('URL.createObjectURL');
  NodeURL.revokeObjectURL = noop;
  NodeURL.canParse = function (url, base) {
    try { new NodeURL(url, base); return true; } catch (e) { return false; }
  };
  G.URL = NodeURL;
  G.URLSearchParams = NodeURLSearchParams;

  var urlModule = {
    URL: NodeURL,
    URLSearchParams: NodeURLSearchParams,
    parse: function (urlStr, parseQuery) {
      var u;
      try { u = new NodeURL(String(urlStr)); }
      catch (e) {
        return { href: String(urlStr), protocol: null, host: null, hostname: null,
                 port: null, pathname: String(urlStr), search: null, query: null,
                 hash: null, path: String(urlStr), auth: null, slashes: null };
      }
      return {
        href: u.href, protocol: u.protocol, host: u.host || null,
        hostname: u.hostname || null, port: u.port || null,
        pathname: u.pathname, search: u.search || null,
        query: parseQuery ? querystringModule.parse(u.search.replace(/^\?/, ''))
                           : (u.search ? u.search.slice(1) : null),
        hash: u.hash || null, path: u.pathname + u.search,
        auth: u.username ? u.username + (u.password ? ':' + u.password : '') : null,
        slashes: true
      };
    },
    format: function (obj) {
      if (typeof obj === 'string') return obj;
      if (obj instanceof NodeURL) return obj.href;
      var protocol = obj.protocol || 'http:';
      var host = obj.host || ((obj.hostname || '') + (obj.port ? ':' + obj.port : ''));
      var pathname = obj.pathname || '/';
      var search = obj.search || (obj.query
        ? '?' + (typeof obj.query === 'string' ? obj.query : querystringModule.stringify(obj.query)) : '');
      return protocol + (host ? '//' + (obj.auth ? obj.auth + '@' : '') + host : '') +
             pathname + search + (obj.hash || '');
    },
    resolve: function (from, to) { return new NodeURL(String(to), String(from)).href; },
    domainToASCII: function (d) {
      d = String(d);
      if (/[^\x00-\x7F]/.test(d)) throw zhError('当前引擎不支持国际化域名转码');
      return d.toLowerCase();
    },
    domainToUnicode: function (d) { return String(d); },
    fileURLToPath: function (url) {
      var u = typeof url === 'string' ? new NodeURL(url) : url;
      if (u.protocol !== 'file:') throw new TypeError('The URL must be of scheme file');
      return decodeURIComponent(u.pathname);
    },
    pathToFileURL: function (p) {
      return new NodeURL('file://' + pathPosix.resolve(String(p))
        .split('/').map(function (seg) { return encodeURIComponent(seg); }).join('/'));
    },
    Url: function Url() {}
  };
  urlModule.default = urlModule;

  /* ---------- string_decoder ---------- */
  function StringDecoder(encoding) {
    this.encoding = normEnc(encoding || 'utf8');
    this._pending = [];
  }
  StringDecoder.prototype.write = function (buf) {
    var bytes = this._pending.concat(bytesOf(buf));
    this._pending = [];
    if (this.encoding === 'utf8') {
      /* hold back an incomplete trailing sequence */
      var i = bytes.length - 1, cont = 0;
      while (i >= 0 && (bytes[i] & 0xC0) === 0x80 && cont < 3) { i--; cont++; }
      if (i >= 0 && bytes[i] >= 0xC2) {
        var need = bytes[i] >= 0xF0 ? 4 : bytes[i] >= 0xE0 ? 3 : 2;
        if (bytes.length - i < need) {
          this._pending = bytes.slice(i);
          bytes = bytes.slice(0, i);
        }
      }
    }
    return bytesToString(bytes, this.encoding);
  };
  StringDecoder.prototype.end = function (buf) {
    var out = buf ? this.write(buf) : '';
    if (this._pending.length) {
      out += bytesToString(this._pending, this.encoding);
      this._pending = [];
    }
    return out;
  };
  var stringDecoderModule = { StringDecoder: StringDecoder };

  /* ---------- stream ----------
     Function constructors (not ES classes): bundle code in the wild does
     util.inherits(Sub, stream.Writable) + Writable.call(this), which ES
     classes reject. Node's own streams are callable constructors too. */
  function StreamBase() {
    EventEmitter.call(this);
    this.destroyed = false;
    this._destroyed = false;
  }
  StreamBase.prototype = Object.create(EventEmitter.prototype);
  StreamBase.prototype.constructor = StreamBase;
  StreamBase.prototype.destroy = function (err) {
    if (this.destroyed) return this;
    this.destroyed = true;
    this._destroyed = true;
    var self = this;
    if (typeof this._destroyImpl === 'function') {
      try {
        this._destroyImpl(err || null, function (destroyErr) {
          Promise.resolve().then(function () {
            if (destroyErr || err) self.emit('error', destroyErr || err);
            self.emit('close');
          });
        });
        return this;
      } catch (e) { err = e; }
    }
    Promise.resolve().then(function () {
      if (err) self.emit('error', err);
      self.emit('close');
    });
    return this;
  };
  function chunkToBuffer(chunk, encoding) {
    if (chunk === null || chunk === undefined) return null;
    if (NodeBuffer.isBuffer(chunk)) return chunk;
    if (typeof chunk === 'string') return NodeBuffer.from(chunk, encoding || 'utf8');
    if (ArrayBuffer.isView(chunk) || chunk instanceof ArrayBuffer) return NodeBuffer.from(bytesOf(chunk));
    return chunk;
  }
  function Readable(options) {
    if (!(this instanceof Readable)) return new Readable(options);
    StreamBase.call(this);
    options = options || {};
    this.readable = true;
    this.readableEnded = false;
    this.readableFlowing = null;
    this.readableObjectMode = !!options.objectMode;
    this.readableHighWaterMark = options.highWaterMark || 16384;
    this.readableLength = 0;
    this._buffer = [];
    this._ended = false;
    this._encoding = null;
    this._reading = false;
    if (typeof options.read === 'function') this._read = options.read;
    if (typeof options.destroy === 'function') this._destroyImpl = options.destroy;
    if (typeof options.construct === 'function') {
      var self = this;
      options.construct.call(this, function (err) { if (err) self.destroy(err); });
    }
  }
  Readable.prototype = Object.create(StreamBase.prototype);
  Readable.prototype.constructor = Readable;
  Readable.prototype._read = function () {};
  Readable.prototype.setEncoding = function (enc) { this._encoding = enc; return this; };
  Readable.prototype.push = function (chunk, encoding) {
    if (chunk === null) {
      if (!this._ended) {
        this._ended = true;
        this._maybeEnd();
      }
      return false;
    }
    var data = this.readableObjectMode ? chunk : chunkToBuffer(chunk, encoding);
    this._buffer.push(data);
    this.readableLength += data && data.length ? data.length : 1;
    this._drain();
    return this.readableLength < this.readableHighWaterMark;
  };
  Readable.prototype.unshift = function (chunk, encoding) {
    if (chunk === null) { this.push(null); return; }
    var data = this.readableObjectMode ? chunk : chunkToBuffer(chunk, encoding);
    this._buffer.unshift(data);
    this.readableLength += data && data.length ? data.length : 1;
    this._drain();
  };
  Readable.prototype._maybeEnd = function () {
    if (this._ended && !this._buffer.length && !this.readableEnded) {
      this.readableEnded = true;
      this.readable = false;
      var self = this;
      Promise.resolve().then(function () {
        self.emit('end');
        if (!self.destroyed) { self.destroyed = true; self.emit('close'); }
      });
    }
  };
  Readable.prototype._drain = function () {
    var self = this;
    if (!this.readableFlowing) {
      if (this.listenerCount('readable')) {
        Promise.resolve().then(function () { self.emit('readable'); });
      }
      return;
    }
    Promise.resolve().then(function () {
      while (self.readableFlowing && self._buffer.length) {
        var chunk = self._buffer.shift();
        self.readableLength -= chunk && chunk.length ? chunk.length : 1;
        var out = self._encoding && NodeBuffer.isBuffer(chunk)
          ? chunk.toString(self._encoding) : chunk;
        self.emit('data', out);
      }
      if (!self._buffer.length && !self._ended && !self.destroyed) {
        try { self._read(self.readableHighWaterMark); } catch (e) { self.destroy(e); }
      }
      self._maybeEnd();
    });
  };
  Readable.prototype.read = function (size) {
    if (!this._buffer.length) {
      if (!this._ended) {
        try { this._read(size || this.readableHighWaterMark); } catch (e) { this.destroy(e); }
      }
      if (!this._buffer.length) { this._maybeEnd(); return null; }
    }
    if (this.readableObjectMode || size === undefined || size === null) {
      var chunk = this._buffer.shift();
      this.readableLength -= chunk && chunk.length ? chunk.length : 1;
      this._maybeEnd();
      if (this._encoding && NodeBuffer.isBuffer(chunk)) return chunk.toString(this._encoding);
      return chunk;
    }
    var parts = [], total = 0;
    while (this._buffer.length && total < size) {
      var c = this._buffer[0];
      if (total + c.length <= size) {
        parts.push(this._buffer.shift());
        total += c.length;
      } else {
        var take = size - total;
        parts.push(c.subarray(0, take));
        this._buffer[0] = c.subarray(take);
        total += take;
      }
    }
    this.readableLength -= total;
    var out = NodeBuffer.concat(parts, total);
    this._maybeEnd();
    return this._encoding ? out.toString(this._encoding) : out;
  };
  Readable.prototype.on = function (name, fn) {
    var result = EventEmitter.prototype.on.call(this, name, fn);
    if (name === 'data') {
      if (this.readableFlowing !== false) {
        this.readableFlowing = true;
        this._drain();
      }
    } else if (name === 'readable' && this._buffer.length) {
      var self = this;
      Promise.resolve().then(function () { self.emit('readable'); });
    }
    return result;
  };
  Readable.prototype.addListener = Readable.prototype.on;
  Readable.prototype.pause = function () {
    this.readableFlowing = false;
    this.emit('pause');
    return this;
  };
  Readable.prototype.resume = function () {
    if (!this.readableFlowing) {
      this.readableFlowing = true;
      this.emit('resume');
      this._drain();
    }
    return this;
  };
  Readable.prototype.isPaused = function () { return this.readableFlowing === false; };
  Readable.prototype.pipe = function (dest, options) {
    var self = this;
    function onData(chunk) {
      var ok = dest.write(chunk);
      if (ok === false && self.pause) self.pause();
    }
    function onDrain() { if (self.resume) self.resume(); }
    function onEnd() { if (!options || options.end !== false) dest.end(); }
    this.on('data', onData);
    if (dest.on) dest.on('drain', onDrain);
    this.once('end', onEnd);
    this._pipes = this._pipes || [];
    this._pipes.push({ dest: dest, onData: onData, onEnd: onEnd });
    if (dest.emit) dest.emit('pipe', this);
    return dest;
  };
  Readable.prototype.unpipe = function (dest) {
    var self = this;
    (this._pipes || []).forEach(function (p) {
      if (!dest || p.dest === dest) {
        self.removeListener('data', p.onData);
        self.removeListener('end', p.onEnd);
        if (p.dest.emit) p.dest.emit('unpipe', self);
      }
    });
    this._pipes = (this._pipes || []).filter(function (p) { return dest && p.dest !== dest; });
    return this;
  };
  Readable.prototype.wrap = function (oldStream) {
    var self = this;
    oldStream.on('data', function (chunk) { self.push(chunk); });
    oldStream.on('end', function () { self.push(null); });
    oldStream.on('error', function (e) { self.destroy(e); });
    return this;
  };
  Readable.prototype[Symbol.asyncIterator] = function () {
    var self = this;
    var queue = [], waiters = [], ended = false, failure = null;
    function onData(chunk) {
      if (waiters.length) waiters.shift().resolve({ value: chunk, done: false });
      else queue.push(chunk);
    }
    function onEnd() {
      ended = true;
      while (waiters.length) waiters.shift().resolve({ value: undefined, done: true });
    }
    function onError(err) {
      failure = err;
      while (waiters.length) waiters.shift().reject(err);
    }
    this.on('data', onData);
    this.once('end', onEnd);
    this.once('error', onError);
    return {
      next: function () {
        if (queue.length) return Promise.resolve({ value: queue.shift(), done: false });
        if (failure) return Promise.reject(failure);
        if (ended) return Promise.resolve({ value: undefined, done: true });
        return new Promise(function (resolve, reject) {
          waiters.push({ resolve: resolve, reject: reject });
        });
      },
      return: function () {
        self.removeListener('data', onData);
        self.removeListener('end', onEnd);
        self.removeListener('error', onError);
        return Promise.resolve({ value: undefined, done: true });
      },
      [Symbol.asyncIterator]: function () { return this; }
    };
  };
  Readable.from = function (iterable, options) {
    var readable = new Readable(Object.assign({}, options, { objectMode: true }));
    (async function () {
      try {
        if (iterable && typeof iterable[Symbol.asyncIterator] === 'function') {
          for await (var chunk of iterable) readable.push(chunk);
        } else {
          for (var item of iterable) readable.push(item);
        }
        readable.push(null);
      } catch (e) { readable.destroy(e); }
    })();
    return readable;
  };
  Readable.fromWeb = function () { throw zhError('当前引擎不支持 stream.Readable.fromWeb'); };
  Readable.toWeb = function () { throw zhError('当前引擎不支持 stream.Readable.toWeb'); };

  function writableMixin(proto) {
    proto._initWritable = function (options) {
      this.writable = true;
      this.writableEnded = false;
      this.writableFinished = false;
      this.writableObjectMode = !!(options && options.objectMode);
      this.writableHighWaterMark = (options && options.highWaterMark) || 16384;
      this.writableLength = 0;
      this._corked = 0;
      this._writeBuffer = [];
      if (options && typeof options.write === 'function') this._write = options.write;
      if (options && typeof options.writev === 'function') this._writev = options.writev;
      if (options && typeof options.final === 'function') this._final = options.final;
    };
    proto._write = function (chunk, encoding, cb) { cb(); };
    proto.write = function (chunk, encoding, cb) {
      if (typeof encoding === 'function') { cb = encoding; encoding = null; }
      if (this.writableEnded || this.destroyed) {
        var err = zhError('write after end');
        if (cb) Promise.resolve().then(function () { cb(err); });
        this.emit('error', err);
        return false;
      }
      var data = this.writableObjectMode ? chunk : chunkToBuffer(chunk, encoding);
      this.writableLength += data && data.length ? data.length : 1;
      var self = this;
      var done = function (writeErr) {
        self.writableLength -= data && data.length ? data.length : 1;
        if (cb) cb(writeErr || null);
        if (writeErr) self.destroy(writeErr);
        else self.emit('drain');
      };
      if (this._corked > 0) {
        this._writeBuffer.push({ chunk: data, encoding: encoding, cb: done });
        return true;
      }
      try { this._write(data, encoding || 'utf8', done); }
      catch (e) { done(e); }
      return this.writableLength < this.writableHighWaterMark;
    };
    proto.cork = function () { this._corked++; };
    proto.uncork = function () {
      if (this._corked > 0) this._corked--;
      if (this._corked === 0 && this._writeBuffer.length) {
        var buffered = this._writeBuffer;
        this._writeBuffer = [];
        var self = this;
        buffered.forEach(function (item) {
          try { self._write(item.chunk, item.encoding || 'utf8', item.cb); }
          catch (e) { item.cb(e); }
        });
      }
    };
    proto.end = function (chunk, encoding, cb) {
      if (typeof chunk === 'function') { cb = chunk; chunk = null; }
      if (typeof encoding === 'function') { cb = encoding; encoding = null; }
      var self = this;
      function finish() {
        if (self.writableFinished) { if (cb) cb(); return; }
        self.writableEnded = true;
        self.writable = false;
        function emitFinish() {
          self.writableFinished = true;
          self.emit('finish');
          if (cb) cb();
          if (!self._noAutoClose &&
              (self.readable === undefined || self.readableEnded || !self.readable)) {
            if (!self.destroyed) { self.destroyed = true; self.emit('close'); }
          }
        }
        if (typeof self._final === 'function') {
          try { self._final(function (err) { if (err) self.destroy(err); else emitFinish(); }); }
          catch (e) { self.destroy(e); }
        } else emitFinish();
      }
      if (chunk !== null && chunk !== undefined) this.write(chunk, encoding, finish);
      else Promise.resolve().then(finish);
      return this;
    };
    proto.setDefaultEncoding = function () { return this; };
  }
  function Writable(options) {
    if (!(this instanceof Writable)) return new Writable(options);
    StreamBase.call(this);
    this._initWritable(options || {});
    if (options && typeof options.destroy === 'function') this._destroyImpl = options.destroy;
    if (options && typeof options.construct === 'function') {
      var self = this;
      options.construct.call(this, function (err) { if (err) self.destroy(err); });
    }
  }
  Writable.prototype = Object.create(StreamBase.prototype);
  Writable.prototype.constructor = Writable;
  writableMixin(Writable.prototype);

  function Duplex(options) {
    if (!(this instanceof Duplex)) return new Duplex(options);
    Readable.call(this, options || {});
    this._initWritable(options || {});
    this.allowHalfOpen = !options || options.allowHalfOpen !== false;
  }
  Duplex.prototype = Object.create(Readable.prototype);
  Duplex.prototype.constructor = Duplex;
  writableMixin(Duplex.prototype);

  function Transform(options) {
    if (!(this instanceof Transform)) return new Transform(options);
    Duplex.call(this, options || {});
    if (options && typeof options.transform === 'function') this._transform = options.transform;
    if (options && typeof options.flush === 'function') this._flush = options.flush;
  }
  Transform.prototype = Object.create(Duplex.prototype);
  Transform.prototype.constructor = Transform;
  Transform.prototype._transform = function (chunk, encoding, cb) { cb(null, chunk); };
  Transform.prototype._write = function (chunk, encoding, cb) {
    var self = this;
    try {
      this._transform(chunk, encoding, function (err, data) {
        if (err) { cb(err); return; }
        if (data !== null && data !== undefined) self.push(data);
        cb();
      });
    } catch (e) { cb(e); }
  };
  Transform.prototype._final = function (cb) {
    var self = this;
    function done(err, data) {
      if (data !== null && data !== undefined) self.push(data);
      self.push(null);
      cb(err || null);
    }
    if (typeof this._flush === 'function') {
      try { this._flush(done); } catch (e) { done(e); }
    } else done();
  };
  function PassThrough(options) {
    if (!(this instanceof PassThrough)) return new PassThrough(options);
    Transform.call(this, options || {});
  }
  PassThrough.prototype = Object.create(Transform.prototype);
  PassThrough.prototype.constructor = PassThrough;

  function streamPipeline() {
    var args = Array.prototype.slice.call(arguments);
    var cb = typeof args[args.length - 1] === 'function' ? args.pop() : null;
    if (args.length === 1 && Array.isArray(args[0])) args = args[0];
    var streams = args;
    var errored = false;
    function onError(err) {
      if (errored) return;
      errored = true;
      streams.forEach(function (s) { if (s.destroy) s.destroy(); });
      if (cb) cb(err);
    }
    for (var i = 0; i < streams.length - 1; i++) {
      streams[i].once('error', onError);
      streams[i].pipe(streams[i + 1]);
    }
    var last = streams[streams.length - 1];
    last.once('error', onError);
    last.once('finish', function () { if (!errored && cb) cb(null); });
    last.once('end', function () { if (!errored && cb) cb(null); });
    return last;
  }
  function streamFinished(stream, options, cb) {
    if (typeof options === 'function') { cb = options; options = null; }
    var called = false;
    function done(err) {
      if (called) return;
      called = true;
      cleanup();
      if (cb) cb(err || null);
    }
    function onEnd() { done(null); }
    function onFinish() { done(null); }
    function onError(err) { done(err); }
    function onClose() {
      if (stream.readableEnded || stream.writableFinished || stream.destroyed) done(null);
    }
    function cleanup() {
      stream.removeListener('end', onEnd);
      stream.removeListener('finish', onFinish);
      stream.removeListener('error', onError);
      stream.removeListener('close', onClose);
    }
    stream.once('end', onEnd);
    stream.once('finish', onFinish);
    stream.once('error', onError);
    stream.once('close', onClose);
    if (stream.readableEnded || stream.writableFinished) {
      Promise.resolve().then(function () { done(null); });
    }
    return cleanup;
  }
  var streamModule = StreamBase;
  streamModule.Stream = StreamBase;
  streamModule.Readable = Readable;
  streamModule.Writable = Writable;
  streamModule.Duplex = Duplex;
  streamModule.Transform = Transform;
  streamModule.PassThrough = PassThrough;
  streamModule.pipeline = streamPipeline;
  streamModule.finished = streamFinished;
  streamModule.addAbortSignal = function (signal, stream) { return stream; };
  streamModule.isReadable = function (s) { return !!s && s.readable === true; };
  streamModule.isWritable = function (s) { return !!s && s.writable === true; };
  streamModule.isDuplex = function (s) { return s instanceof Duplex; };
  streamModule.isTransform = function (s) { return s instanceof Transform; };
  streamModule.isErrored = function () { return false; };
  streamModule.isDisturbed = function () { return false; };
  streamModule.compose = notImpl('stream.compose');
  streamModule.promises = {
    pipeline: function () {
      var args = Array.prototype.slice.call(arguments);
      return new Promise(function (resolve, reject) {
        args.push(function (err) { err ? reject(err) : resolve(); });
        streamPipeline.apply(null, args);
      });
    },
    finished: function (stream, options) {
      return new Promise(function (resolve, reject) {
        streamFinished(stream, options, function (err) { err ? reject(err) : resolve(); });
      });
    }
  };
  streamModule.default = streamModule;

  /* ---------- fs (in-memory VFS; nothing persists across evals) ---------- */
  var vfs = new Map();
  function vfsNorm(p) {
    var s = String(p);
    if (s.indexOf('file://') === 0) s = urlModule.fileURLToPath(s);
    return pathPosix.resolve('/', s);
  }
  function vfsSeedDir(p) {
    if (!vfs.has(p)) vfs.set(p, { type: 'dir', mtime: new Date() });
  }
  vfsSeedDir('/');
  vfsSeedDir('/tmp');
  function fsError(code, syscall, path) {
    var err = new Error(code + ': ' + syscall + " '" + path + "'");
    err.code = code;
    err.syscall = syscall;
    err.path = path;
    err.errno = { ENOENT: -2, EACCES: -13, EEXIST: -17, ENOTDIR: -20, EISDIR: -21, EINVAL: -22 }[code] || -1;
    return err;
  }
  function vfsEntry(p) { return vfs.get(vfsNorm(p)); }
  function vfsEnsureParent(p) {
    var dir = pathPosix.dirname(vfsNorm(p));
    var parts = dir.split('/').filter(Boolean);
    var cur = '';
    parts.forEach(function (part) {
      cur += '/' + part;
      vfsSeedDir(cur);
    });
  }
  function makeStats(entry) {
    var size = entry.type === 'file' ? entry.data.length : 0;
    return {
      dev: 0, ino: 1, mode: entry.type === 'dir' ? 0o40755 : 0o100644,
      nlink: 1, uid: 0, gid: 0, rdev: 0, size: size,
      blksize: 4096, blocks: Math.ceil(size / 512),
      atimeMs: entry.mtime.getTime(), mtimeMs: entry.mtime.getTime(),
      ctimeMs: entry.mtime.getTime(), birthtimeMs: entry.mtime.getTime(),
      atime: entry.mtime, mtime: entry.mtime, ctime: entry.mtime, birthtime: entry.mtime,
      isFile: function () { return entry.type === 'file'; },
      isDirectory: function () { return entry.type === 'dir'; },
      isSymbolicLink: function () { return entry.type === 'symlink'; },
      isBlockDevice: function () { return false; },
      isCharacterDevice: function () { return false; },
      isFIFO: function () { return false; },
      isSocket: function () { return false; }
    };
  }
  function fsReadFileSync(path, options) {
    var entry = vfsEntry(path);
    if (!entry) throw fsError('ENOENT', 'open', String(path));
    if (entry.type === 'dir') throw fsError('EISDIR', 'read', String(path));
    if (entry.type === 'symlink') return fsReadFileSync(entry.target, options);
    var enc = typeof options === 'string' ? options : options && options.encoding;
    var buf = NodeBuffer.from(entry.data.slice());
    return enc ? buf.toString(enc) : buf;
  }
  function fsWriteFileSync(path, data, options) {
    var p = vfsNorm(path);
    var entry = vfs.get(p);
    if (entry && entry.type === 'dir') throw fsError('EISDIR', 'open', String(path));
    vfsEnsureParent(p);
    var enc = typeof options === 'string' ? options : options && options.encoding;
    var flag = options && options.flag;
    var bytes = typeof data === 'string' ? stringToBytes(data, enc || 'utf8') : bytesOf(data);
    if (flag === 'a' || flag === 'ax' || flag === 'a+') {
      var existing = entry && entry.type === 'file' ? entry.data : [];
      bytes = existing.concat(bytes);
    }
    vfs.set(p, { type: 'file', data: bytes, mtime: new Date() });
  }
  var fdTable = new Map();
  var fdSeq = 10;
  var fsModule = {
    constants: {
      F_OK: 0, R_OK: 4, W_OK: 2, X_OK: 1,
      O_RDONLY: 0, O_WRONLY: 1, O_RDWR: 2, O_CREAT: 64, O_EXCL: 128,
      O_TRUNC: 512, O_APPEND: 1024, O_DIRECTORY: 65536, O_NOFOLLOW: 131072,
      COPYFILE_EXCL: 1, COPYFILE_FICLONE: 2, COPYFILE_FICLONE_FORCE: 4
    },
    existsSync: function (path) {
      try { return !!vfsEntry(path); } catch (e) { return false; }
    },
    accessSync: function (path) {
      if (!vfsEntry(path)) throw fsError('ENOENT', 'access', String(path));
    },
    statSync: function (path) {
      var entry = vfsEntry(path);
      if (!entry) throw fsError('ENOENT', 'stat', String(path));
      if (entry.type === 'symlink') return fsModule.statSync(entry.target);
      return makeStats(entry);
    },
    lstatSync: function (path) {
      var entry = vfsEntry(path);
      if (!entry) throw fsError('ENOENT', 'lstat', String(path));
      return makeStats(entry);
    },
    fstatSync: function (fd) {
      var rec = fdTable.get(fd);
      if (!rec) throw fsError('EINVAL', 'fstat', String(fd));
      return makeStats(vfs.get(rec.path) || { type: 'file', data: [], mtime: new Date() });
    },
    readFileSync: fsReadFileSync,
    writeFileSync: fsWriteFileSync,
    appendFileSync: function (path, data, options) {
      var opts = typeof options === 'object' && options ? Object.assign({}, options) : {};
      if (typeof options === 'string') opts.encoding = options;
      opts.flag = 'a';
      fsWriteFileSync(path, data, opts);
    },
    mkdirSync: function (path, options) {
      var p = vfsNorm(path);
      if (vfs.has(p)) {
        if (options && options.recursive) return undefined;
        throw fsError('EEXIST', 'mkdir', String(path));
      }
      if (options && options.recursive) vfsEnsureParent(p + '/x');
      else if (!vfs.has(pathPosix.dirname(p))) throw fsError('ENOENT', 'mkdir', String(path));
      vfsSeedDir(p);
      return options && options.recursive ? p : undefined;
    },
    mkdtempSync: function (prefix) {
      var p = vfsNorm(String(prefix) + Math.random().toString(36).slice(2, 8));
      vfsEnsureParent(p + '/x');
      vfsSeedDir(p);
      return p;
    },
    readdirSync: function (path, options) {
      var p = vfsNorm(path);
      var entry = vfs.get(p);
      if (!entry) throw fsError('ENOENT', 'scandir', String(path));
      if (entry.type !== 'dir') throw fsError('ENOTDIR', 'scandir', String(path));
      var prefix = p === '/' ? '/' : p + '/';
      var names = [];
      vfs.forEach(function (v, key) {
        if (key.indexOf(prefix) === 0) {
          var rest = key.slice(prefix.length);
          if (rest && rest.indexOf('/') < 0) names.push(rest);
        }
      });
      names.sort();
      if (options && options.withFileTypes) {
        return names.map(function (name) {
          var child = vfs.get(prefix + name);
          return {
            name: name, parentPath: p, path: p,
            isFile: function () { return child.type === 'file'; },
            isDirectory: function () { return child.type === 'dir'; },
            isSymbolicLink: function () { return child.type === 'symlink'; },
            isBlockDevice: function () { return false; },
            isCharacterDevice: function () { return false; },
            isFIFO: function () { return false; },
            isSocket: function () { return false; }
          };
        });
      }
      return names;
    },
    unlinkSync: function (path) {
      var p = vfsNorm(path);
      var entry = vfs.get(p);
      if (!entry) throw fsError('ENOENT', 'unlink', String(path));
      if (entry.type === 'dir') throw fsError('EISDIR', 'unlink', String(path));
      vfs.delete(p);
    },
    rmdirSync: function (path, options) { fsModule.rmSync(path, options); },
    rmSync: function (path, options) {
      var p = vfsNorm(path);
      if (!vfs.has(p)) {
        if (options && options.force) return;
        throw fsError('ENOENT', 'rm', String(path));
      }
      var keys = [];
      vfs.forEach(function (v, key) {
        if (key === p || key.indexOf(p + '/') === 0) keys.push(key);
      });
      if (keys.length > 1 && !(options && options.recursive)) {
        throw fsError('ENOTDIR', 'rmdir', String(path));
      }
      keys.forEach(function (k) { vfs.delete(k); });
    },
    renameSync: function (from, to) {
      var src = vfsNorm(from), dst = vfsNorm(to);
      if (!vfs.has(src)) throw fsError('ENOENT', 'rename', String(from));
      var moves = [];
      vfs.forEach(function (v, key) {
        if (key === src || key.indexOf(src + '/') === 0) moves.push([key, v]);
      });
      moves.forEach(function (pair) { vfs.delete(pair[0]); });
      vfsEnsureParent(dst);
      moves.forEach(function (pair) {
        vfs.set(dst + pair[0].slice(src.length), pair[1]);
      });
    },
    copyFileSync: function (from, to) {
      fsWriteFileSync(to, fsReadFileSync(from));
    },
    cpSync: function (from, to) {
      var entry = vfsEntry(from);
      if (!entry) throw fsError('ENOENT', 'cp', String(from));
      if (entry.type === 'file') { fsModule.copyFileSync(from, to); return; }
      fsModule.mkdirSync(to, { recursive: true });
      fsModule.readdirSync(from).forEach(function (name) {
        fsModule.cpSync(pathPosix.join(String(from), name), pathPosix.join(String(to), name));
      });
    },
    realpathSync: function (path) {
      var p = vfsNorm(path);
      var entry = vfs.get(p);
      if (!entry) throw fsError('ENOENT', 'realpath', String(path));
      if (entry.type === 'symlink') return fsModule.realpathSync(entry.target);
      return p;
    },
    readlinkSync: function (path) {
      var entry = vfsEntry(path);
      if (!entry) throw fsError('ENOENT', 'readlink', String(path));
      if (entry.type !== 'symlink') throw fsError('EINVAL', 'readlink', String(path));
      return entry.target;
    },
    symlinkSync: function (target, path) {
      var p = vfsNorm(path);
      vfsEnsureParent(p);
      vfs.set(p, { type: 'symlink', target: String(target), mtime: new Date() });
    },
    linkSync: function (from, to) { fsModule.copyFileSync(from, to); },
    chmodSync: function (path) { if (!vfsEntry(path)) throw fsError('ENOENT', 'chmod', String(path)); },
    chownSync: function (path) { if (!vfsEntry(path)) throw fsError('ENOENT', 'chown', String(path)); },
    utimesSync: function (path, atime, mtime) {
      var entry = vfsEntry(path);
      if (!entry) throw fsError('ENOENT', 'utimes', String(path));
      entry.mtime = mtime instanceof Date ? mtime : new Date(mtime);
    },
    truncateSync: function (path, len) {
      var entry = vfsEntry(path);
      if (!entry || entry.type !== 'file') throw fsError('ENOENT', 'truncate', String(path));
      var n = len || 0;
      if (entry.data.length > n) entry.data = entry.data.slice(0, n);
      while (entry.data.length < n) entry.data.push(0);
    },
    openSync: function (path, flags) {
      var p = vfsNorm(path);
      var entry = vfs.get(p);
      var f = String(flags || 'r');
      if (!entry) {
        if (f.indexOf('w') >= 0 || f.indexOf('a') >= 0 || f.indexOf('+') >= 0) {
          vfsEnsureParent(p);
          entry = { type: 'file', data: [], mtime: new Date() };
          vfs.set(p, entry);
        } else throw fsError('ENOENT', 'open', String(path));
      }
      if (f.indexOf('w') >= 0 && entry.type === 'file') entry.data = [];
      var fd = fdSeq++;
      fdTable.set(fd, { path: p, pos: f.indexOf('a') >= 0 ? (entry.data ? entry.data.length : 0) : 0 });
      return fd;
    },
    closeSync: function (fd) { fdTable.delete(fd); },
    readSync: function (fd, buffer, offset, length, position) {
      var rec = fdTable.get(fd);
      if (!rec) throw fsError('EINVAL', 'read', String(fd));
      var entry = vfs.get(rec.path);
      var pos = position === null || position === undefined ? rec.pos : position;
      var n = Math.max(0, Math.min(length, entry.data.length - pos));
      for (var i = 0; i < n; i++) buffer[(offset || 0) + i] = entry.data[pos + i];
      if (position === null || position === undefined) rec.pos += n;
      return n;
    },
    writeSync: function (fd, buffer, offset, length, position) {
      var rec = fdTable.get(fd);
      if (!rec) throw fsError('EINVAL', 'write', String(fd));
      var entry = vfs.get(rec.path);
      if (!entry || entry.type !== 'file') throw fsError('EINVAL', 'write', String(fd));
      var bytes;
      if (typeof buffer === 'string') {
        bytes = stringToBytes(buffer, typeof offset === 'string' ? offset : 'utf8');
        offset = 0; length = bytes.length;
      } else {
        bytes = bytesOf(buffer).slice(offset || 0,
          length === undefined ? undefined : (offset || 0) + length);
      }
      var pos = position === null || position === undefined ? rec.pos : position;
      while (entry.data.length < pos) entry.data.push(0);
      for (var i = 0; i < bytes.length; i++) entry.data[pos + i] = bytes[i];
      entry.mtime = new Date();
      if (position === null || position === undefined) rec.pos = pos + bytes.length;
      return bytes.length;
    },
    fsyncSync: function () {},
    fdatasyncSync: function () {},
    ftruncateSync: function (fd, len) {
      var rec = fdTable.get(fd);
      if (rec) fsModule.truncateSync(rec.path, len);
    },
    createReadStream: function (path, options) {
      var readable = new Readable(options || {});
      Promise.resolve().then(function () {
        try {
          var data = fsReadFileSync(path);
          var enc = options && options.encoding;
          readable.push(enc ? data.toString(enc) : data);
          readable.push(null);
        } catch (e) { readable.destroy(e); }
      });
      readable.path = String(path);
      return readable;
    },
    createWriteStream: function (path, options) {
      var chunks = [];
      var writable = new Writable(options || {});
      writable.path = String(path);
      writable._write = function (chunk, enc, cb) { chunks.push(bytesOf(chunk)); cb(); };
      writable._final = function (cb) {
        try {
          var flag = options && options.flags;
          fsWriteFileSync(path, NodeBuffer.concat(chunks.map(function (c) {
            return NodeBuffer.from(c);
          })), { flag: flag });
          cb();
        } catch (e) { cb(e); }
      };
      return writable;
    },
    watch: function () {
      var watcher = new EventEmitter();
      watcher.close = noop;
      watcher.ref = function () { return watcher; };
      watcher.unref = function () { return watcher; };
      return watcher;
    },
    watchFile: function () {
      var watcher = new EventEmitter();
      watcher.stop = noop;
      return watcher;
    },
    unwatchFile: noop,
    globSync: notImpl('fs.globSync'),
    opendirSync: function (path) {
      var names = fsModule.readdirSync(path);
      var i = 0;
      return {
        path: String(path),
        readSync: function () { return i < names.length ? { name: names[i++] } : null; },
        closeSync: noop,
        close: function (cb) { if (cb) cb(); }
      };
    }
  };
  /* callback API derived from sync implementations */
  ['readFile', 'writeFile', 'appendFile', 'stat', 'lstat', 'readdir', 'mkdir',
   'rmdir', 'rm', 'unlink', 'rename', 'copyFile', 'access', 'realpath',
   'readlink', 'symlink', 'chmod', 'utimes', 'truncate', 'mkdtemp', 'open',
   'close', 'read', 'write', 'fsync', 'fstat'].forEach(function (name) {
    if (typeof fsModule[name] === 'function') return;
    fsModule[name] = function () {
      var args = Array.prototype.slice.call(arguments);
      var cb = typeof args[args.length - 1] === 'function' ? args.pop() : noop;
      var syncName = name + 'Sync';
      Promise.resolve().then(function () {
        try {
          var result = fsModule[syncName].apply(null, args);
          if (name === 'read') cb(null, result, args[1]);
          else if (name === 'write') cb(null, result, args[1]);
          else cb(null, result);
        } catch (e) { cb(e); }
      });
    };
  });
  fsModule.exists = function (path, cb) {
    var exists = fsModule.existsSync(path);
    if (cb) Promise.resolve().then(function () { cb(exists); });
  };
  function fsPromisesMethod(name) {
    return function () {
      var args = arguments;
      return Promise.resolve().then(function () {
        return fsModule[name + 'Sync'].apply(null, args);
      });
    };
  }
  fsModule.promises = {
    readFile: fsPromisesMethod('readFile'),
    writeFile: fsPromisesMethod('writeFile'),
    appendFile: fsPromisesMethod('appendFile'),
    stat: fsPromisesMethod('stat'),
    lstat: fsPromisesMethod('lstat'),
    readdir: fsPromisesMethod('readdir'),
    mkdir: fsPromisesMethod('mkdir'),
    rmdir: fsPromisesMethod('rmdir'),
    rm: fsPromisesMethod('rm'),
    unlink: fsPromisesMethod('unlink'),
    rename: fsPromisesMethod('rename'),
    copyFile: fsPromisesMethod('copyFile'),
    access: fsPromisesMethod('access'),
    realpath: fsPromisesMethod('realpath'),
    readlink: fsPromisesMethod('readlink'),
    symlink: fsPromisesMethod('symlink'),
    chmod: fsPromisesMethod('chmod'),
    utimes: fsPromisesMethod('utimes'),
    truncate: fsPromisesMethod('truncate'),
    mkdtemp: fsPromisesMethod('mkdtemp'),
    open: function (path, flags) {
      return Promise.resolve().then(function () {
        var fd = fsModule.openSync(path, flags);
        return {
          fd: fd,
          read: function (buffer, offset, length, position) {
            var bytesRead = fsModule.readSync(fd, buffer, offset, length, position);
            return Promise.resolve({ bytesRead: bytesRead, buffer: buffer });
          },
          write: function (buffer, offset, length, position) {
            var bytesWritten = fsModule.writeSync(fd, buffer, offset, length, position);
            return Promise.resolve({ bytesWritten: bytesWritten, buffer: buffer });
          },
          readFile: function (options) { return fsModule.promises.readFile(path, options); },
          writeFile: function (data, options) { return fsModule.promises.writeFile(path, data, options); },
          stat: function () { return Promise.resolve(fsModule.fstatSync(fd)); },
          sync: function () { return Promise.resolve(); },
          datasync: function () { return Promise.resolve(); },
          truncate: function (len) { fsModule.ftruncateSync(fd, len); return Promise.resolve(); },
          close: function () { fsModule.closeSync(fd); return Promise.resolve(); },
          createReadStream: function (options) { return fsModule.createReadStream(path, options); },
          createWriteStream: function (options) { return fsModule.createWriteStream(path, options); }
        };
      });
    },
    constants: fsModule.constants,
    watch: notImpl('fs.promises.watch')
  };
  fsModule.default = fsModule;

  /* ---------- crypto (hash/hmac/pbkdf2 real; ciphers explicit error) ---------- */
  function rotl(x, n) { return ((x << n) | (x >>> (32 - n))) | 0; }
  function rotr(x, n) { return ((x >>> n) | (x << (32 - n))) | 0; }
  function md5Bytes(input) {
    var S = [7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,
             5,9,14,20,5,9,14,20,5,9,14,20,5,9,14,20,
             4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,
             6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21];
    var K = [];
    for (var i = 0; i < 64; i++) K.push(Math.floor(Math.abs(Math.sin(i + 1)) * 4294967296) | 0);
    var bytes = input.slice();
    var bitLenLo = (input.length << 3) >>> 0;
    var bitLenHi = Math.floor(input.length / 536870912) >>> 0;
    bytes.push(0x80);
    while (bytes.length % 64 !== 56) bytes.push(0);
    for (var j = 0; j < 4; j++) bytes.push((bitLenLo >>> (8 * j)) & 255);
    for (var k = 0; k < 4; k++) bytes.push((bitLenHi >>> (8 * k)) & 255);
    var a0 = 0x67452301 | 0, b0 = 0xefcdab89 | 0, c0 = 0x98badcfe | 0, d0 = 0x10325476 | 0;
    for (var off = 0; off < bytes.length; off += 64) {
      var M = [];
      for (var m = 0; m < 16; m++) {
        M.push(bytes[off + m * 4] | (bytes[off + m * 4 + 1] << 8) |
               (bytes[off + m * 4 + 2] << 16) | (bytes[off + m * 4 + 3] << 24));
      }
      var A = a0, B = b0, C = c0, D = d0;
      for (var t = 0; t < 64; t++) {
        var F, g;
        if (t < 16) { F = (B & C) | (~B & D); g = t; }
        else if (t < 32) { F = (D & B) | (~D & C); g = (5 * t + 1) % 16; }
        else if (t < 48) { F = B ^ C ^ D; g = (3 * t + 5) % 16; }
        else { F = C ^ (B | ~D); g = (7 * t) % 16; }
        F = (F + A + K[t] + M[g]) | 0;
        A = D; D = C; C = B;
        B = (B + rotl(F, S[t])) | 0;
      }
      a0 = (a0 + A) | 0; b0 = (b0 + B) | 0; c0 = (c0 + C) | 0; d0 = (d0 + D) | 0;
    }
    var out = [];
    [a0, b0, c0, d0].forEach(function (w) {
      for (var i = 0; i < 4; i++) out.push((w >>> (8 * i)) & 255);
    });
    return out;
  }
  function sha1Bytes(input) {
    var bytes = input.slice();
    var bitLen = input.length * 8;
    bytes.push(0x80);
    while (bytes.length % 64 !== 56) bytes.push(0);
    for (var j = 7; j >= 0; j--) bytes.push(Math.floor(bitLen / Math.pow(2, 8 * j)) & 255);
    var h = [0x67452301 | 0, 0xEFCDAB89 | 0, 0x98BADCFE | 0, 0x10325476 | 0, 0xC3D2E1F0 | 0];
    for (var off = 0; off < bytes.length; off += 64) {
      var w = [];
      for (var m = 0; m < 16; m++) {
        w.push((bytes[off + m * 4] << 24) | (bytes[off + m * 4 + 1] << 16) |
               (bytes[off + m * 4 + 2] << 8) | bytes[off + m * 4 + 3]);
      }
      for (var t = 16; t < 80; t++) w.push(rotl(w[t-3] ^ w[t-8] ^ w[t-14] ^ w[t-16], 1));
      var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
      for (var i = 0; i < 80; i++) {
        var f, k;
        if (i < 20) { f = (b & c) | (~b & d); k = 0x5A827999; }
        else if (i < 40) { f = b ^ c ^ d; k = 0x6ED9EBA1; }
        else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC; }
        else { f = b ^ c ^ d; k = 0xCA62C1D6; }
        var temp = (rotl(a, 5) + f + e + k + w[i]) | 0;
        e = d; d = c; c = rotl(b, 30); b = a; a = temp;
      }
      h[0] = (h[0] + a) | 0; h[1] = (h[1] + b) | 0; h[2] = (h[2] + c) | 0;
      h[3] = (h[3] + d) | 0; h[4] = (h[4] + e) | 0;
    }
    var out = [];
    h.forEach(function (word) {
      for (var i = 3; i >= 0; i--) out.push((word >>> (8 * i)) & 255);
    });
    return out;
  }
  var SHA256_K = [0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,0xfc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x6ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2];
  function sha256Bytes(input, initH, outLen) {
    var bytes = input.slice();
    var bitLen = input.length * 8;
    bytes.push(0x80);
    while (bytes.length % 64 !== 56) bytes.push(0);
    for (var j = 7; j >= 0; j--) bytes.push(Math.floor(bitLen / Math.pow(2, 8 * j)) & 255);
    var h = (initH || [0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,
                        0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19]).map(function (x) { return x | 0; });
    for (var off = 0; off < bytes.length; off += 64) {
      var w = [];
      for (var m = 0; m < 16; m++) {
        w.push((bytes[off + m * 4] << 24) | (bytes[off + m * 4 + 1] << 16) |
               (bytes[off + m * 4 + 2] << 8) | bytes[off + m * 4 + 3]);
      }
      for (var t = 16; t < 64; t++) {
        var s0 = rotr(w[t-15], 7) ^ rotr(w[t-15], 18) ^ (w[t-15] >>> 3);
        var s1 = rotr(w[t-2], 17) ^ rotr(w[t-2], 19) ^ (w[t-2] >>> 10);
        w.push((w[t-16] + s0 + w[t-7] + s1) | 0);
      }
      var a=h[0],b=h[1],c=h[2],d=h[3],e=h[4],f=h[5],g=h[6],hh=h[7];
      for (var i = 0; i < 64; i++) {
        var S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        var ch = (e & f) ^ (~e & g);
        var temp1 = (hh + S1 + ch + SHA256_K[i] + w[i]) | 0;
        var S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        var maj = (a & b) ^ (a & c) ^ (b & c);
        var temp2 = (S0 + maj) | 0;
        hh = g; g = f; f = e; e = (d + temp1) | 0;
        d = c; c = b; b = a; a = (temp1 + temp2) | 0;
      }
      h[0]=(h[0]+a)|0; h[1]=(h[1]+b)|0; h[2]=(h[2]+c)|0; h[3]=(h[3]+d)|0;
      h[4]=(h[4]+e)|0; h[5]=(h[5]+f)|0; h[6]=(h[6]+g)|0; h[7]=(h[7]+hh)|0;
    }
    var out = [];
    h.forEach(function (word) {
      for (var i = 3; i >= 0; i--) out.push((word >>> (8 * i)) & 255);
    });
    return outLen ? out.slice(0, outLen) : out;
  }
  var HASH_ALGOS = {
    md5: { fn: md5Bytes, blockSize: 64, digestSize: 16 },
    sha1: { fn: sha1Bytes, blockSize: 64, digestSize: 20 },
    sha224: { fn: function (b) {
      return sha256Bytes(b, [0xc1059ed8,0x367cd507,0x3070dd17,0xf70e5939,
                             0xffc00b31,0x68581511,0x64f98fa7,0xbefa4fa4], 28);
    }, blockSize: 64, digestSize: 28 },
    sha256: { fn: function (b) { return sha256Bytes(b); }, blockSize: 64, digestSize: 32 }
  };
  function hashAlgo(name) {
    var key = String(name || '').toLowerCase().replace(/[-_]/g, '');
    var algo = HASH_ALGOS[key];
    if (!algo) throw zhError('当前引擎不支持哈希算法 ' + name);
    return algo;
  }
  class Hash extends Transform {
    constructor(algorithm) {
      super();
      this._algo = hashAlgo(algorithm);
      this._chunks = [];
      this._digested = false;
    }
    update(data, encoding) {
      if (this._digested) throw zhError('Digest already called');
      var bytes = typeof data === 'string' ? stringToBytes(data, encoding || 'utf8') : bytesOf(data);
      this._chunks.push(bytes);
      return this;
    }
    digest(encoding) {
      this._digested = true;
      var all = [];
      this._chunks.forEach(function (c) { all = all.concat(c); });
      var out = NodeBuffer.from(this._algo.fn(all));
      return encoding ? out.toString(encoding) : out;
    }
    _transform(chunk, enc, cb) { this.update(chunk); cb(); }
    _flush(cb) { this.push(this.digest()); cb(); }
    copy() {
      var h = new Hash('md5');
      h._algo = this._algo;
      h._chunks = this._chunks.map(function (c) { return c.slice(); });
      return h;
    }
  }
  function hmacBytes(algorithm, key, data) {
    var algo = hashAlgo(algorithm);
    var keyBytes = typeof key === 'string' ? stringToBytes(key, 'utf8') : bytesOf(key);
    if (keyBytes.length > algo.blockSize) keyBytes = algo.fn(keyBytes);
    while (keyBytes.length < algo.blockSize) keyBytes.push(0);
    var ipad = keyBytes.map(function (b) { return b ^ 0x36; });
    var opad = keyBytes.map(function (b) { return b ^ 0x5c; });
    return algo.fn(opad.concat(algo.fn(ipad.concat(data))));
  }
  class Hmac extends Transform {
    constructor(algorithm, key) {
      super();
      this._algorithm = algorithm;
      this._key = key;
      this._chunks = [];
      hashAlgo(algorithm);
    }
    update(data, encoding) {
      var bytes = typeof data === 'string' ? stringToBytes(data, encoding || 'utf8') : bytesOf(data);
      this._chunks.push(bytes);
      return this;
    }
    digest(encoding) {
      var all = [];
      this._chunks.forEach(function (c) { all = all.concat(c); });
      var out = NodeBuffer.from(hmacBytes(this._algorithm, this._key, all));
      return encoding ? out.toString(encoding) : out;
    }
    _transform(chunk, enc, cb) { this.update(chunk); cb(); }
    _flush(cb) { this.push(this.digest()); cb(); }
  }
  function randomBytesShim(size, cb) {
    var out = new NodeBuffer(size);
    for (var i = 0; i < size; i++) out[i] = Math.floor(Math.random() * 256);
    if (cb) Promise.resolve().then(function () { cb(null, out); });
    return out;
  }
  var cryptoModule = {
    createHash: function (algorithm) { return new Hash(algorithm); },
    createHmac: function (algorithm, key) { return new Hmac(algorithm, key); },
    Hash: Hash,
    Hmac: Hmac,
    randomBytes: randomBytesShim,
    randomFillSync: function (buf, offset, size) {
      offset = offset || 0;
      size = size === undefined ? buf.length - offset : size;
      for (var i = 0; i < size; i++) buf[offset + i] = Math.floor(Math.random() * 256);
      return buf;
    },
    randomFill: function (buf, offset, size, cb) {
      if (typeof offset === 'function') { cb = offset; offset = 0; size = buf.length; }
      if (typeof size === 'function') { cb = size; size = buf.length - (offset || 0); }
      var out = cryptoModule.randomFillSync(buf, offset, size);
      if (cb) Promise.resolve().then(function () { cb(null, out); });
    },
    randomInt: function (min, max, cb) {
      if (max === undefined || typeof max === 'function') { cb = max; max = min; min = 0; }
      var v = min + Math.floor(Math.random() * (max - min));
      if (cb) Promise.resolve().then(function () { cb(null, v); });
      return v;
    },
    randomUUID: function () { return G.crypto.randomUUID(); },
    getRandomValues: function (arr) { return G.crypto.getRandomValues(arr); },
    timingSafeEqual: function (a, b) {
      var x = bytesOf(a), y = bytesOf(b);
      if (x.length !== y.length) throw new RangeError('Input buffers must have the same byte length');
      var diff = 0;
      for (var i = 0; i < x.length; i++) diff |= x[i] ^ y[i];
      return diff === 0;
    },
    pbkdf2Sync: function (password, salt, iterations, keylen, digest) {
      var pass = typeof password === 'string' ? stringToBytes(password, 'utf8') : bytesOf(password);
      var saltBytes = typeof salt === 'string' ? stringToBytes(salt, 'utf8') : bytesOf(salt);
      var algo = hashAlgo(digest || 'sha1');
      var out = [];
      var block = 1;
      while (out.length < keylen) {
        var blockBytes = [(block >>> 24) & 255, (block >>> 16) & 255,
                          (block >>> 8) & 255, block & 255];
        var u = hmacBytes(digest || 'sha1', pass, saltBytes.concat(blockBytes));
        var t = u.slice();
        for (var i = 1; i < iterations; i++) {
          u = hmacBytes(digest || 'sha1', pass, u);
          for (var j = 0; j < t.length; j++) t[j] ^= u[j];
        }
        out = out.concat(t);
        block++;
      }
      return NodeBuffer.from(out.slice(0, keylen));
    },
    pbkdf2: function (password, salt, iterations, keylen, digest, cb) {
      if (typeof digest === 'function') { cb = digest; digest = 'sha1'; }
      Promise.resolve().then(function () {
        try { cb(null, cryptoModule.pbkdf2Sync(password, salt, iterations, keylen, digest)); }
        catch (e) { cb(e); }
      });
    },
    createCipheriv: function () { throw zhError('这个接口用到 AES 等对称加密（node:crypto），当前引擎跑不了'); },
    createDecipheriv: function () { throw zhError('这个接口用到 AES 等对称解密（node:crypto），当前引擎跑不了'); },
    createCipher: function () { throw zhError('这个接口用到对称加密（node:crypto），当前引擎跑不了'); },
    createDecipher: function () { throw zhError('这个接口用到对称解密（node:crypto），当前引擎跑不了'); },
    createSign: notImpl('crypto.createSign'),
    createVerify: notImpl('crypto.createVerify'),
    createECDH: notImpl('crypto.createECDH'),
    generateKeyPair: notImpl('crypto.generateKeyPair'),
    generateKeyPairSync: notImpl('crypto.generateKeyPairSync'),
    createPrivateKey: notImpl('crypto.createPrivateKey'),
    createPublicKey: notImpl('crypto.createPublicKey'),
    createSecretKey: function (key) { return { type: 'secret', export: function () { return NodeBuffer.from(bytesOf(key)); } }; },
    scryptSync: notImpl('crypto.scryptSync'),
    scrypt: notImpl('crypto.scrypt'),
    hkdfSync: notImpl('crypto.hkdfSync'),
    getHashes: function () { return Object.keys(HASH_ALGOS); },
    getCiphers: function () { return []; },
    getCurves: function () { return []; },
    constants: {},
    webcrypto: G.crypto,
    subtle: G.crypto.subtle,
    Certificate: notImpl('crypto.Certificate'),
    DiffieHellmanGroup: notImpl('crypto.DiffieHellmanGroup'),
    ECDH: notImpl('crypto.ECDH'),
    KeyObject: function KeyObject() {},
    setEngine: notImpl('crypto.setEngine'),
    secureHeapUsed: function () { return { total: 0, min: 0, used: 0, utilization: 0 }; }
  };
  cryptoModule.default = cryptoModule;

  /* ---------- zlib (explicit error; host HTTP already decompresses) ---------- */
  function zlibError() {
    return zhError('这个接口用到 zlib 压缩/解压，当前引擎跑不了');
  }
  var zlibModule = {
    constants: {
      Z_NO_FLUSH: 0, Z_PARTIAL_FLUSH: 1, Z_SYNC_FLUSH: 2, Z_FULL_FLUSH: 3,
      Z_FINISH: 4, Z_BLOCK: 5, Z_TREES: 6, Z_OK: 0, Z_STREAM_END: 1,
      Z_NEED_DICT: 2, Z_ERRNO: -1, Z_STREAM_ERROR: -2, Z_DATA_ERROR: -3,
      Z_MEM_ERROR: -4, Z_BUF_ERROR: -5, Z_VERSION_ERROR: -6,
      Z_NO_COMPRESSION: 0, Z_BEST_SPEED: 1, Z_BEST_COMPRESSION: 9,
      Z_DEFAULT_COMPRESSION: -1, Z_FILTERED: 1, Z_HUFFMAN_ONLY: 2,
      Z_RLE: 3, Z_FIXED: 4, Z_DEFAULT_STRATEGY: 0,
      BROTLI_OPERATION_PROCESS: 0, BROTLI_OPERATION_FLUSH: 1, BROTLI_OPERATION_FINISH: 2
    },
    gzipSync: function () { throw zlibError(); },
    gunzipSync: function () { throw zlibError(); },
    deflateSync: function () { throw zlibError(); },
    inflateSync: function () { throw zlibError(); },
    deflateRawSync: function () { throw zlibError(); },
    inflateRawSync: function () { throw zlibError(); },
    brotliCompressSync: function () { throw zlibError(); },
    brotliDecompressSync: function () { throw zlibError(); },
    unzipSync: function () { throw zlibError(); },
    crc32: function (data, value) {
      var bytes = typeof data === 'string' ? stringToBytes(data, 'utf8') : bytesOf(data);
      var crc = (value || 0) ^ 0xFFFFFFFF;
      for (var i = 0; i < bytes.length; i++) {
        crc ^= bytes[i];
        for (var j = 0; j < 8; j++) crc = (crc >>> 1) ^ (0xEDB88320 & -(crc & 1));
      }
      return (crc ^ 0xFFFFFFFF) >>> 0;
    }
  };
  ['gzip', 'gunzip', 'deflate', 'inflate', 'deflateRaw', 'inflateRaw',
   'brotliCompress', 'brotliDecompress', 'unzip'].forEach(function (name) {
    zlibModule[name] = function (data, options, cb) {
      if (typeof options === 'function') cb = options;
      if (cb) Promise.resolve().then(function () { cb(zlibError()); });
      else throw zlibError();
    };
    var StreamName = 'create' + name.charAt(0).toUpperCase() + name.slice(1);
    zlibModule[StreamName] = function () {
      var t = new Transform();
      t._transform = function (chunk, enc, cb) { cb(zlibError()); };
      return t;
    };
  });
  zlibModule.Gzip = zlibModule.createGzip;
  zlibModule.Gunzip = zlibModule.createGunzip;
  zlibModule.Deflate = zlibModule.createDeflate;
  zlibModule.Inflate = zlibModule.createInflate;
  zlibModule.default = zlibModule;

  /* ---------- net / tls / dns ---------- */
  class NetSocket extends Duplex {
    constructor(options) {
      super(options || {});
      this.remoteAddress = undefined;
      this.remotePort = undefined;
      this.remoteFamily = undefined;
      this.localAddress = undefined;
      this.localPort = undefined;
      this.encrypted = !!(options && options.encrypted);
      this.connecting = false;
      this.pending = true;
      this.timeout = 0;
      this.bytesRead = 0;
      this.bytesWritten = 0;
      this._writeChunks = [];
    }
    _write(chunk, enc, cb) {
      this._writeChunks.push(bytesOf(chunk));
      this.bytesWritten += chunk && chunk.length ? chunk.length : 0;
      cb();
    }
    connect() {
      var self = this;
      this.connecting = true;
      Promise.resolve().then(function () {
        self.connecting = false;
        self.destroy(zhError('当前引擎不支持直连 TCP socket'));
      });
      return this;
    }
    setTimeout(ms, cb) {
      this.timeout = ms;
      if (cb) this.once('timeout', cb);
      return this;
    }
    setNoDelay() { return this; }
    setKeepAlive() { return this; }
    setEncoding(enc) { this._encoding = enc; return this; }
    address() { return {}; }
    unref() { return this; }
    ref() { return this; }
    resetAndDestroy() { this.destroy(); return this; }
  }
  class NetServer extends EventEmitter {
    constructor(options, handler) {
      super();
      if (typeof options === 'function') { handler = options; options = {}; }
      this._handler = handler || null;
      if (handler) this.on('connection', handler);
      this.listening = false;
      this.maxConnections = 0;
      this.connections = 0;
      this._address = null;
    }
    listen() {
      var args = Array.prototype.slice.call(arguments);
      var cb = typeof args[args.length - 1] === 'function' ? args.pop() : null;
      var port = 0, host = '127.0.0.1';
      if (typeof args[0] === 'number') { port = args[0]; if (typeof args[1] === 'string') host = args[1]; }
      else if (args[0] && typeof args[0] === 'object') {
        port = args[0].port || 0;
        host = args[0].host || host;
      }
      this._address = { port: port, address: host, family: 'IPv4' };
      this.listening = true;
      var self = this;
      Promise.resolve().then(function () {
        self.emit('listening');
        if (cb) cb();
      });
      return this;
    }
    address() { return this._address; }
    close(cb) {
      this.listening = false;
      var self = this;
      Promise.resolve().then(function () {
        self.emit('close');
        if (cb) cb();
      });
      return this;
    }
    ref() { return this; }
    unref() { return this; }
    getConnections(cb) { if (cb) Promise.resolve().then(function () { cb(null, 0); }); }
    setTimeout() { return this; }
  }
  var netModule = {
    Server: NetServer,
    Socket: NetSocket,
    createServer: function (options, handler) { return new NetServer(options, handler); },
    connect: function () {
      var socket = new NetSocket();
      return socket.connect.apply(socket, arguments);
    },
    createConnection: function () {
      var socket = new NetSocket();
      return socket.connect.apply(socket, arguments);
    },
    isIP: function (s) { return netModule.isIPv4(s) ? 4 : netModule.isIPv6(s) ? 6 : 0; },
    isIPv4: function (s) {
      var parts = String(s).split('.');
      return parts.length === 4 && parts.every(function (p) {
        return /^\d+$/.test(p) && Number(p) >= 0 && Number(p) <= 255;
      });
    },
    isIPv6: function (s) { return String(s).indexOf(':') >= 0 && /^[0-9a-fA-F:]+$/.test(String(s)); },
    BlockList: function BlockList() {
      this.addAddress = noop; this.addRange = noop; this.addSubnet = noop;
      this.check = function () { return false; };
    },
    SocketAddress: function SocketAddress(options) {
      options = options || {};
      this.address = options.address || '127.0.0.1';
      this.port = options.port || 0;
      this.family = options.family || 'ipv4';
      this.flowlabel = options.flowlabel || 0;
    },
    getDefaultAutoSelectFamily: function () { return false; },
    setDefaultAutoSelectFamily: noop
  };
  netModule.default = netModule;

  class TLSSocket extends NetSocket {
    constructor(socket, options) {
      super(options || {});
      this.encrypted = true;
      this.authorized = false;
      this.authorizationError = null;
    }
    getPeerCertificate() { return {}; }
    getCipher() { return {}; }
    getProtocol() { return null; }
    getSession() { return undefined; }
    setMaxSendFragment() { return true; }
    renegotiate(options, cb) { if (cb) cb(zhError('当前引擎不支持 TLS renegotiate')); }
  }
  var tlsModule = {
    TLSSocket: TLSSocket,
    Server: NetServer,
    createServer: function (options, handler) { return new NetServer(options, handler); },
    connect: function () {
      var socket = new TLSSocket();
      return socket.connect.apply(socket, arguments);
    },
    createSecureContext: function () { return {}; },
    checkServerIdentity: function () { return undefined; },
    getCiphers: function () { return []; },
    rootCertificates: [],
    DEFAULT_MIN_VERSION: 'TLSv1.2',
    DEFAULT_MAX_VERSION: 'TLSv1.3',
    constants: {}
  };
  tlsModule.default = tlsModule;

  function dnsError(hostname) {
    var err = zhError('当前引擎不支持 DNS 解析: ' + hostname);
    err.code = 'ENOTFOUND';
    err.hostname = hostname;
    return err;
  }
  var dnsModule = {
    lookup: function (hostname, options, cb) {
      if (typeof options === 'function') { cb = options; options = {}; }
      var host = String(hostname);
      Promise.resolve().then(function () {
        if (host === 'localhost') {
          if (options && options.all) cb(null, [{ address: '127.0.0.1', family: 4 }]);
          else cb(null, '127.0.0.1', 4);
        } else if (netModule.isIP(host)) {
          if (options && options.all) cb(null, [{ address: host, family: netModule.isIP(host) }]);
          else cb(null, host, netModule.isIP(host));
        } else cb(dnsError(host));
      });
    },
    lookupService: function (address, port, cb) {
      Promise.resolve().then(function () { cb(dnsError(address)); });
    },
    getServers: function () { return []; },
    setServers: noop,
    Resolver: function Resolver() {
      this.setServers = noop;
      this.getServers = function () { return []; };
      this.resolve = function (host, cb) { if (cb) cb(dnsError(host)); };
      this.resolve4 = this.resolve;
      this.resolve6 = this.resolve;
      this.reverse = this.resolve;
    },
    constants: { BADRESP: 1, NOTFOUND: 4 }
  };
  ['resolve', 'resolve4', 'resolve6', 'resolveAny', 'resolveCname', 'resolveMx',
   'resolveNaptr', 'resolveNs', 'resolvePtr', 'resolveSoa', 'resolveSrv',
   'resolveTxt', 'reverse'].forEach(function (name) {
    dnsModule[name] = function (hostname) {
      var cb = arguments[arguments.length - 1];
      if (typeof cb === 'function') {
        Promise.resolve().then(function () { cb(dnsError(hostname)); });
      }
    };
  });
  dnsModule.promises = {
    lookup: function (hostname, options) {
      return new Promise(function (resolve, reject) {
        dnsModule.lookup(hostname, options || {}, function (err, address, family) {
          if (err) reject(err);
          else if (options && options.all) resolve(address);
          else resolve({ address: address, family: family });
        });
      });
    },
    lookupService: function (address, port) {
      return Promise.reject(dnsError(address));
    },
    getServers: function () { return []; },
    setServers: noop,
    Resolver: dnsModule.Resolver
  };
  ['resolve', 'resolve4', 'resolve6', 'resolveAny', 'resolveCname', 'resolveMx',
   'resolveNaptr', 'resolveNs', 'resolvePtr', 'resolveSoa', 'resolveSrv',
   'resolveTxt', 'reverse'].forEach(function (name) {
    dnsModule.promises[name] = function (hostname) { return Promise.reject(dnsError(hostname)); };
  });
  dnsModule.default = dnsModule;

  /* ---------- http / https (client via host request, server no-op) ---------- */
  var HTTP_METHODS = ['ACL','BIND','CHECKOUT','CONNECT','COPY','DELETE','GET','HEAD',
    'LINK','LOCK','M-SEARCH','MERGE','MKACTIVITY','MKCALENDAR','MKCOL','MOVE',
    'NOTIFY','OPTIONS','PATCH','POST','PROPFIND','PROPPATCH','PURGE','PUT',
    'REBIND','REPORT','SEARCH','SOURCE','SUBSCRIBE','TRACE','UNBIND','UNLINK',
    'UNLOCK','UNSUBSCRIBE'];
  var HTTP_STATUS = {
    100:'Continue',101:'Switching Protocols',102:'Processing',200:'OK',201:'Created',
    202:'Accepted',203:'Non-Authoritative Information',204:'No Content',
    205:'Reset Content',206:'Partial Content',207:'Multi-Status',301:'Moved Permanently',
    302:'Found',303:'See Other',304:'Not Modified',307:'Temporary Redirect',
    308:'Permanent Redirect',400:'Bad Request',401:'Unauthorized',403:'Forbidden',
    404:'Not Found',405:'Method Not Allowed',406:'Not Acceptable',408:'Request Timeout',
    409:'Conflict',410:'Gone',411:'Length Required',413:'Payload Too Large',
    414:'URI Too Long',415:'Unsupported Media Type',416:'Range Not Satisfiable',
    418:"I'm a Teapot",422:'Unprocessable Entity',429:'Too Many Requests',
    500:'Internal Server Error',501:'Not Implemented',502:'Bad Gateway',
    503:'Service Unavailable',504:'Gateway Timeout'
  };
  class IncomingMessage extends Readable {
    constructor(options) {
      super(options || {});
      this.statusCode = 200;
      this.statusMessage = 'OK';
      this.headers = {};
      this.rawHeaders = [];
      this.httpVersion = '1.1';
      this.httpVersionMajor = 1;
      this.httpVersionMinor = 1;
      this.complete = false;
      this.aborted = false;
      this.socket = null;
      this.connection = null;
      this.method = undefined;
      this.url = undefined;
      this.trailers = {};
      this.rawTrailers = [];
    }
    setTimeout(ms, cb) { if (cb) this.once('timeout', cb); return this; }
  }
  class ServerResponse extends Writable {
    constructor(req) {
      super();
      this.statusCode = 200;
      this.statusMessage = undefined;
      this.headersSent = false;
      this._headers = Object.create(null);
      this.req = req || null;
      this.socket = null;
      this.connection = null;
      this._bodyChunks = [];
    }
    _write(chunk, enc, cb) { this._bodyChunks.push(bytesOf(chunk)); cb(); }
    setHeader(name, value) { this._headers[String(name).toLowerCase()] = value; return this; }
    getHeader(name) { return this._headers[String(name).toLowerCase()]; }
    getHeaders() { return Object.assign({}, this._headers); }
    getHeaderNames() { return Object.keys(this._headers); }
    hasHeader(name) { return String(name).toLowerCase() in this._headers; }
    removeHeader(name) { delete this._headers[String(name).toLowerCase()]; return this; }
    writeHead(statusCode, statusMessage, headers) {
      this.statusCode = statusCode;
      if (typeof statusMessage === 'object') { headers = statusMessage; statusMessage = undefined; }
      if (statusMessage) this.statusMessage = statusMessage;
      if (headers) {
        var self = this;
        Object.keys(headers).forEach(function (k) { self.setHeader(k, headers[k]); });
      }
      this.headersSent = true;
      return this;
    }
    writeContinue(cb) { if (cb) Promise.resolve().then(cb); }
    addTrailers() {}
    flushHeaders() { this.headersSent = true; }
    setTimeout(ms, cb) { if (cb) this.once('timeout', cb); return this; }
  }
  class HttpAgent extends EventEmitter {
    constructor(options) {
      super();
      this.options = options || {};
      this.maxSockets = this.options.maxSockets || Infinity;
      this.maxFreeSockets = this.options.maxFreeSockets || 256;
      this.sockets = {};
      this.freeSockets = {};
      this.requests = {};
      this.keepAliveMsecs = this.options.keepAliveMsecs || 1000;
    }
    createConnection() { throw zhError('当前引擎不支持直连 TCP socket'); }
    destroy() {}
    getName(options) {
      return [options.host || 'localhost', options.port || '', options.localAddress || '',
              options.family || ''].join(':');
    }
  }
  function parseHttpOptions(args, defaultProtocol) {
    var options = {};
    var cb = null;
    args.forEach(function (arg) {
      if (typeof arg === 'function') cb = arg;
      else if (typeof arg === 'string' || arg instanceof NodeURL) {
        var u = new NodeURL(String(arg));
        options.protocol = u.protocol;
        options.hostname = u.hostname;
        options.port = u.port;
        options.path = u.pathname + u.search;
        if (u.username) options.auth = u.username + (u.password ? ':' + u.password : '');
      } else if (arg && typeof arg === 'object') Object.assign(options, arg);
    });
    options.protocol = options.protocol || defaultProtocol;
    options.method = String(options.method || 'GET').toUpperCase();
    options.headers = options.headers || {};
    if (!options.path) options.path = '/';
    return { options: options, cb: cb };
  }
  function buildHttpUrl(options) {
    if (options.href) return options.href;
    var protocol = options.protocol || 'http:';
    var host = options.hostname || options.host || 'localhost';
    var port = options.port;
    var path = options.path || '/';
    var auth = options.auth ? options.auth + '@' : '';
    return protocol + '//' + auth + host + (port ? ':' + port : '') + path;
  }
  class ClientRequest extends Writable {
    constructor(options, cb) {
      super();
      this._options = options;
      this.method = options.method;
      this.path = options.path;
      this.host = options.hostname || options.host || 'localhost';
      this.protocol = options.protocol;
      this._headers = Object.create(null);
      var self = this;
      Object.keys(options.headers || {}).forEach(function (k) {
        self._headers[k.toLowerCase()] = options.headers[k];
      });
      if (options.auth && !this._headers.authorization) {
        this._headers.authorization = 'Basic ' + b64Encode(stringToBytes(options.auth, 'utf8'), false);
      }
      this._bodyChunks = [];
      this._sent = false;
      this._noAutoClose = true;
      this.aborted = false;
      this.destroyed = false;
      this.socket = null;
      this.connection = null;
      this.reusedSocket = false;
      if (cb) this.once('response', cb);
      if (options.signal) {
        var signal = options.signal;
        if (signal.aborted) {
          Promise.resolve().then(function () { self.destroy(signal.reason || zhError('请求已取消')); });
        } else if (signal.addEventListener) {
          signal.addEventListener('abort', function () {
            self.destroy(signal.reason || zhError('请求已取消'));
          }, { once: true });
        }
      }
    }
    _write(chunk, enc, cb) { this._bodyChunks.push(bytesOf(chunk)); cb(); }
    setHeader(name, value) { this._headers[String(name).toLowerCase()] = value; return this; }
    getHeader(name) { return this._headers[String(name).toLowerCase()]; }
    getHeaders() { return Object.assign({}, this._headers); }
    getHeaderNames() { return Object.keys(this._headers); }
    hasHeader(name) { return String(name).toLowerCase() in this._headers; }
    removeHeader(name) { delete this._headers[String(name).toLowerCase()]; return this; }
    setTimeout(ms, cb) {
      this._timeout = ms;
      if (cb) this.once('timeout', cb);
      return this;
    }
    setNoDelay() { return this; }
    setSocketKeepAlive() { return this; }
    flushHeaders() { this._send(); }
    abort() { this.destroy(zhError('请求已取消')); }
    _final(cb) { this._send(); cb(); }
    _send() {
      if (this._sent || this.destroyed) return;
      this._sent = true;
      var self = this;
      var url = buildHttpUrl(this._options);
      var headers = {};
      Object.keys(this._headers).forEach(function (k) {
        /* 剥掉压缩/连接类头再交宿主：蜘蛛自带
           Accept-Encoding: gzip, deflate, br 时，宿主 OkHttp 见手动
           头就关透明解压，body.bytes() 回压缩字节按 UTF-8 解成乱码，
           cheerio 解析恒空（2026-12-09 真机猫源 Jable 分类只剩静态
           两颗、列表暂无的根因）。剥掉后宿主自己协商 gzip 并解压。 */
        var lk = String(k).toLowerCase();
        if (lk === 'accept-encoding' || lk === 'connection' ||
            lk === 'host' || lk === 'content-length') return;
        var v = self._headers[k];
        headers[k] = Array.isArray(v) ? v.join(', ') : String(v);
      });
      var bodyBytes = [];
      this._bodyChunks.forEach(function (c) { bodyBytes = bodyBytes.concat(c); });
      var body = bodyBytes.length ? bytesToString(bodyBytes, 'utf8') : '';
      var socket = new NetSocket({ encrypted: this.protocol === 'https:' });
      socket.remoteAddress = this.host;
      socket.remotePort = Number(this._options.port) ||
        (this.protocol === 'https:' ? 443 : 80);
      socket.remoteFamily = 'IPv4';
      this.socket = socket;
      this.connection = socket;
      Promise.resolve().then(function () {
        if (self.destroyed) return;
        self.emit('socket', socket);
        var responseBody;
        try {
          if (!hostRequest && !hostFetch) throw zhError('宿主网络通道不可用');
          if (hostRequest) {
            /* Shell contract: request({url, method, headers, body}) object,
               or request(urlString). Returns body string, '' on failure. */
            responseBody = hostRequest({
              url: url, method: self.method, headers: headers, body: body
            });
          } else {
            responseBody = hostFetch(url);
          }
        } catch (e) {
          self.destroy(e instanceof Error ? e : zhError(String(e)));
          return;
        }
        if (self.destroyed) return;
        /* 失败显式报错，不静默空：宿主确认被 Cloudflare 挡住时正文带
           \u0001CF 前缀（与海阔 prelude 同口径），宿主失败回空串。
           两者以前都被当 200 空页喂给蜘蛛解析，外观就是分类残缺/
           列表暂无，用户无从判断。 */
        var bodyText = responseBody == null ? '' : String(responseBody);
        if (bodyText.length > 2 && bodyText.charCodeAt(0) === 1 &&
            bodyText.slice(1, 3) === 'CF') {
          self.destroy(zhError('站点被 Cloudflare 盾挡住，取不到页面：' + url));
          return;
        }
        if (!bodyText) {
          self.destroy(zhError('请求失败（宿主返回空）：' + url));
          return;
        }
        var res = new IncomingMessage();
        /* Host channel returns body only: status/headers are not available.
           Report 200 with no headers rather than inventing details. */
        res.statusCode = 200;
        res.statusMessage = 'OK';
        res.headers = {};
        res.rawHeaders = [];
        res.socket = socket;
        res.connection = socket;
        res.req = self;
        self.res = res;
        self.emit('response', res);
        if (responseBody) res.push(NodeBuffer.from(String(responseBody), 'utf8'));
        res.complete = true;
        res.push(null);
      });
    }
  }
  function makeHttpModule(defaultProtocol) {
    var mod = {
      Agent: HttpAgent,
      globalAgent: new HttpAgent({ keepAlive: false }),
      ClientRequest: ClientRequest,
      IncomingMessage: IncomingMessage,
      ServerResponse: ServerResponse,
      Server: NetServer,
      METHODS: HTTP_METHODS.slice(),
      STATUS_CODES: Object.assign({}, HTTP_STATUS),
      maxHeaderSize: 16384,
      createServer: function (options, handler) {
        if (typeof options === 'function') { handler = options; options = {}; }
        var server = new NetServer(options, null);
        server.timeout = 0;
        server.keepAliveTimeout = 5000;
        server.headersTimeout = 60000;
        server.requestTimeout = 0;
        server.maxHeadersCount = null;
        server.maxRequestsPerSocket = 0;
        if (handler) server.on('request', handler);
        server.setTimeout = function (ms, cb) {
          server.timeout = ms;
          if (cb) server.once('timeout', cb);
          return server;
        };
        server.closeAllConnections = noop;
        server.closeIdleConnections = noop;
        return server;
      },
      request: function () {
        var parsed = parseHttpOptions(Array.prototype.slice.call(arguments), defaultProtocol);
        return new ClientRequest(parsed.options, parsed.cb);
      },
      get: function () {
        var req = mod.request.apply(null, arguments);
        req.end();
        return req;
      },
      validateHeaderName: function (name) {
        if (!/^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$/.test(String(name))) {
          throw new TypeError('Invalid character in header name: ' + name);
        }
      },
      validateHeaderValue: function (name, value) {
        if (/[\r\n]/.test(String(value))) {
          throw new TypeError('Invalid character in header value');
        }
      },
      setMaxIdleHTTPParsers: noop,
      _connectionListener: notImpl('http._connectionListener')
    };
    mod.default = mod;
    return mod;
  }
  var httpModule = makeHttpModule('http:');
  var httpsModule = makeHttpModule('https:');

  /* ---------- http2 ---------- */
  var http2Module = {
    constants: {
      HTTP2_HEADER_METHOD: ':method', HTTP2_HEADER_PATH: ':path',
      HTTP2_HEADER_STATUS: ':status', HTTP2_HEADER_AUTHORITY: ':authority',
      HTTP2_HEADER_SCHEME: ':scheme', NGHTTP2_SESSION_SERVER: 0,
      NGHTTP2_SESSION_CLIENT: 1
    },
    createServer: function (options, handler) {
      if (typeof options === 'function') { handler = options; options = {}; }
      var server = new NetServer(options, null);
      if (handler) server.on('request', handler);
      server.setTimeout = function () { return server; };
      server.updateSettings = noop;
      return server;
    },
    createSecureServer: function (options, handler) {
      return http2Module.createServer(options, handler);
    },
    connect: notImpl('http2.connect'),
    getDefaultSettings: function () { return {}; },
    getPackedSettings: notImpl('http2.getPackedSettings'),
    getUnpackedSettings: notImpl('http2.getUnpackedSettings'),
    sensitiveHeaders: Symbol('nodejs.http2.sensitiveHeaders'),
    Http2ServerRequest: IncomingMessage,
    Http2ServerResponse: ServerResponse
  };
  http2Module.default = http2Module;

  /* ---------- tty / worker_threads / async_hooks / diagnostics ---------- */
  function TtyReadStream(fd) {
    Readable.call(this);
    this.fd = fd || 0;
    this.isTTY = false;
    this.isRaw = false;
  }
  TtyReadStream.prototype = Object.create(Readable.prototype);
  TtyReadStream.prototype.setRawMode = function () { return this; };
  function TtyWriteStream(fd) {
    Writable.call(this);
    this.fd = fd || 1;
    this.isTTY = false;
    this.columns = 80;
    this.rows = 24;
  }
  TtyWriteStream.prototype = Object.create(Writable.prototype);
  TtyWriteStream.prototype.clearLine = function (dir, cb) { if (cb) cb(); return true; };
  TtyWriteStream.prototype.clearScreenDown = function (cb) { if (cb) cb(); return true; };
  TtyWriteStream.prototype.cursorTo = function (x, y, cb) {
    if (typeof y === 'function') cb = y;
    if (cb) cb();
    return true;
  };
  TtyWriteStream.prototype.moveCursor = function (dx, dy, cb) { if (cb) cb(); return true; };
  TtyWriteStream.prototype.getColorDepth = function () { return 1; };
  TtyWriteStream.prototype.hasColors = function () { return false; };
  var ttyModule = {
    isatty: function () { return false; },
    ReadStream: TtyReadStream,
    WriteStream: TtyWriteStream
  };
  ttyModule.default = ttyModule;

  class MessagePortShim extends EventEmitter {
    constructor() { super(); this._other = null; this._started = false; }
    postMessage(message) {
      var other = this._other;
      if (!other) return;
      Promise.resolve().then(function () {
        other.emit('message', message);
        if (typeof other.onmessage === 'function') other.onmessage({ data: message });
      });
    }
    start() { this._started = true; }
    close() { this.emit('close'); }
    ref() { return this; }
    unref() { return this; }
  }
  function MessageChannelShim() {
    this.port1 = new MessagePortShim();
    this.port2 = new MessagePortShim();
    this.port1._other = this.port2;
    this.port2._other = this.port1;
  }
  if (typeof G.MessageChannel !== 'function') G.MessageChannel = MessageChannelShim;
  if (typeof G.MessagePort !== 'function') G.MessagePort = MessagePortShim;
  if (typeof G.BroadcastChannel !== 'function') {
    G.BroadcastChannel = function BroadcastChannel(name) {
      EventEmitter.call(this);
      this.name = String(name);
      this.onmessage = null;
    };
    G.BroadcastChannel.prototype = Object.create(EventEmitter.prototype);
    G.BroadcastChannel.prototype.postMessage = noop;
    G.BroadcastChannel.prototype.close = noop;
  }
  var workerThreadsModule = {
    isMainThread: true,
    parentPort: null,
    workerData: null,
    threadId: 0,
    resourceLimits: {},
    Worker: function Worker() { throw zhError('当前引擎不支持 worker_threads.Worker'); },
    MessageChannel: MessageChannelShim,
    MessagePort: MessagePortShim,
    BroadcastChannel: G.BroadcastChannel,
    receiveMessageOnPort: function () { return undefined; },
    markAsUntransferable: noop,
    moveMessagePortToContext: notImpl('worker_threads.moveMessagePortToContext'),
    getEnvironmentData: function () { return undefined; },
    setEnvironmentData: noop,
    SHARE_ENV: Symbol('worker_threads.SHARE_ENV')
  };
  workerThreadsModule.default = workerThreadsModule;

  function AsyncLocalStorage() { this._store = undefined; this._enabled = true; }
  AsyncLocalStorage.prototype.run = function (store, fn) {
    var prev = this._store;
    this._store = store;
    try {
      var result = fn.apply(null, Array.prototype.slice.call(arguments, 2));
      if (result && typeof result.then === 'function') {
        var self = this;
        return result.then(function (v) { self._store = prev; return v; },
                           function (e) { self._store = prev; throw e; });
      }
      this._store = prev;
      return result;
    } catch (e) {
      this._store = prev;
      throw e;
    }
  };
  AsyncLocalStorage.prototype.exit = function (fn) {
    return this.run(undefined, fn);
  };
  AsyncLocalStorage.prototype.enterWith = function (store) { this._store = store; };
  AsyncLocalStorage.prototype.disable = function () { this._enabled = false; this._store = undefined; };
  AsyncLocalStorage.prototype.getStore = function () { return this._store; };
  AsyncLocalStorage.prototype.bind = function (fn) {
    var store = this._store, self = this;
    return function () {
      var prev = self._store;
      self._store = store;
      try { return fn.apply(this, arguments); }
      finally { self._store = prev; }
    };
  };
  AsyncLocalStorage.snapshot = function () {
    return function (fn) { return fn.apply(null, Array.prototype.slice.call(arguments, 1)); };
  };
  function AsyncResource(type, options) {
    this.type = type;
    this._asyncId = 0;
    this._triggerAsyncId = 0;
  }
  AsyncResource.prototype.runInAsyncScope = function (fn, thisArg) {
    return fn.apply(thisArg, Array.prototype.slice.call(arguments, 2));
  };
  AsyncResource.prototype.emitDestroy = function () { return this; };
  AsyncResource.prototype.asyncId = function () { return 0; };
  AsyncResource.prototype.triggerAsyncId = function () { return 0; };
  AsyncResource.prototype.bind = function (fn) {
    var self = this;
    return function () { return self.runInAsyncScope(fn, this, ...arguments); };
  };
  AsyncResource.bind = function (fn) { return fn; };
  var asyncHooksModule = {
    AsyncLocalStorage: AsyncLocalStorage,
    AsyncResource: AsyncResource,
    executionAsyncId: function () { return 0; },
    triggerAsyncId: function () { return 0; },
    executionAsyncResource: function () { return {}; },
    createHook: function () {
      return { enable: function () { return this; }, disable: function () { return this; } };
    },
    asyncWrapProviders: {}
  };
  asyncHooksModule.default = asyncHooksModule;

  function DiagChannel(name) {
    this.name = name;
    this.hasSubscribers = false;
    this._subscribers = [];
  }
  DiagChannel.prototype.subscribe = function (fn) {
    this._subscribers.push(fn);
    this.hasSubscribers = true;
  };
  DiagChannel.prototype.unsubscribe = function (fn) {
    this._subscribers = this._subscribers.filter(function (f) { return f !== fn; });
    this.hasSubscribers = this._subscribers.length > 0;
    return true;
  };
  DiagChannel.prototype.publish = function (message) {
    var self = this;
    this._subscribers.slice().forEach(function (fn) { fn(message, self.name); });
  };
  DiagChannel.prototype.bindStore = noop;
  DiagChannel.prototype.unbindStore = noop;
  DiagChannel.prototype.runStores = function (message, fn, thisArg) {
    this.publish(message);
    return fn.apply(thisArg, Array.prototype.slice.call(arguments, 3));
  };
  var diagChannels = new Map();
  var diagnosticsChannelModule = {
    channel: function (name) {
      if (!diagChannels.has(name)) diagChannels.set(name, new DiagChannel(name));
      return diagChannels.get(name);
    },
    hasSubscribers: function (name) {
      var ch = diagChannels.get(name);
      return !!(ch && ch.hasSubscribers);
    },
    subscribe: function (name, fn) { diagnosticsChannelModule.channel(name).subscribe(fn); },
    unsubscribe: function (name, fn) { return diagnosticsChannelModule.channel(name).unsubscribe(fn); },
    tracingChannel: function (nameOrChannels) {
      var prefix = typeof nameOrChannels === 'string' ? nameOrChannels : 'tracing';
      var tc = {};
      ['start', 'end', 'asyncStart', 'asyncEnd', 'error'].forEach(function (kind) {
        tc[kind] = diagnosticsChannelModule.channel('tracing:' + prefix + ':' + kind);
      });
      tc.hasSubscribers = false;
      tc.subscribe = noop;
      tc.unsubscribe = function () { return true; };
      tc.traceSync = function (fn, context, thisArg) {
        return fn.apply(thisArg, Array.prototype.slice.call(arguments, 3));
      };
      tc.tracePromise = function (fn, context, thisArg) {
        return fn.apply(thisArg, Array.prototype.slice.call(arguments, 3));
      };
      tc.traceCallback = function (fn, position, context, thisArg) {
        return fn.apply(thisArg, Array.prototype.slice.call(arguments, 4));
      };
      return tc;
    },
    Channel: DiagChannel
  };
  diagnosticsChannelModule.default = diagnosticsChannelModule;

  /* ---------- web-ish globals: Headers/Blob/FormData/Request/Response ---------- */
  function HeadersShim(init) {
    this._map = new Map();
    var self = this;
    if (!init) return;
    if (init instanceof HeadersShim) {
      init.forEach(function (v, k) { self.set(k, v); });
    } else if (Array.isArray(init)) {
      init.forEach(function (pair) { self.append(pair[0], pair[1]); });
    } else if (typeof init === 'object') {
      Object.keys(init).forEach(function (k) { self.set(k, init[k]); });
    }
  }
  HeadersShim.prototype.get = function (name) {
    var v = this._map.get(String(name).toLowerCase());
    return v === undefined ? null : v;
  };
  HeadersShim.prototype.set = function (name, value) {
    this._map.set(String(name).toLowerCase(), String(value));
  };
  HeadersShim.prototype.append = function (name, value) {
    var key = String(name).toLowerCase();
    var prev = this._map.get(key);
    this._map.set(key, prev === undefined ? String(value) : prev + ', ' + String(value));
  };
  HeadersShim.prototype.has = function (name) { return this._map.has(String(name).toLowerCase()); };
  HeadersShim.prototype.delete = function (name) { this._map.delete(String(name).toLowerCase()); };
  HeadersShim.prototype.forEach = function (cb, thisArg) {
    var self = this;
    this._map.forEach(function (v, k) { cb.call(thisArg, v, k, self); });
  };
  HeadersShim.prototype.entries = function () { return this._map.entries(); };
  HeadersShim.prototype.keys = function () { return this._map.keys(); };
  HeadersShim.prototype.values = function () { return this._map.values(); };
  HeadersShim.prototype[Symbol.iterator] = function () { return this._map.entries(); };
  if (typeof G.Headers !== 'function') G.Headers = HeadersShim;

  function BlobShim(parts, options) {
    this._bytes = [];
    var self = this;
    (parts || []).forEach(function (part) {
      if (part instanceof BlobShim) self._bytes = self._bytes.concat(part._bytes);
      else if (typeof part === 'string') self._bytes = self._bytes.concat(utf8Encode(part));
      else self._bytes = self._bytes.concat(bytesOf(part));
    });
    this.size = this._bytes.length;
    this.type = options && options.type ? String(options.type) : '';
  }
  BlobShim.prototype.text = function () {
    return Promise.resolve(utf8Decode(this._bytes));
  };
  BlobShim.prototype.arrayBuffer = function () {
    return Promise.resolve(new Uint8Array(this._bytes).buffer);
  };
  BlobShim.prototype.bytes = function () {
    return Promise.resolve(new Uint8Array(this._bytes));
  };
  BlobShim.prototype.slice = function (start, end, contentType) {
    var blob = new BlobShim([], { type: contentType || '' });
    blob._bytes = this._bytes.slice(start, end);
    blob.size = blob._bytes.length;
    return blob;
  };
  BlobShim.prototype.stream = function () {
    throw zhError('当前引擎不支持 Blob.stream');
  };
  if (typeof G.Blob !== 'function') G.Blob = BlobShim;
  if (typeof G.File !== 'function') {
    G.File = function File(parts, name, options) {
      BlobShim.call(this, parts, options);
      this.name = String(name);
      this.lastModified = options && options.lastModified ? options.lastModified : Date.now();
    };
    G.File.prototype = Object.create(BlobShim.prototype);
  }
  function FormDataShim() { this._pairs = []; }
  FormDataShim.prototype.append = function (name, value, filename) {
    this._pairs.push([String(name), value, filename]);
  };
  FormDataShim.prototype.set = function (name, value, filename) {
    this.delete(name);
    this.append(name, value, filename);
  };
  FormDataShim.prototype.get = function (name) {
    for (var i = 0; i < this._pairs.length; i++) {
      if (this._pairs[i][0] === name) return this._pairs[i][1];
    }
    return null;
  };
  FormDataShim.prototype.getAll = function (name) {
    return this._pairs.filter(function (p) { return p[0] === name; })
      .map(function (p) { return p[1]; });
  };
  FormDataShim.prototype.has = function (name) { return this.get(name) !== null; };
  FormDataShim.prototype.delete = function (name) {
    this._pairs = this._pairs.filter(function (p) { return p[0] !== name; });
  };
  FormDataShim.prototype.forEach = function (cb, thisArg) {
    var self = this;
    this._pairs.forEach(function (p) { cb.call(thisArg, p[1], p[0], self); });
  };
  FormDataShim.prototype.entries = function () {
    var pairs = this._pairs.map(function (p) { return [p[0], p[1]]; }), i = 0;
    var it = { next: function () {
      return i < pairs.length ? { value: pairs[i++], done: false } : { value: undefined, done: true };
    } };
    it[Symbol.iterator] = function () { return it; };
    return it;
  };
  FormDataShim.prototype.keys = function () {
    var keys = this._pairs.map(function (p) { return p[0]; }), i = 0;
    var it = { next: function () {
      return i < keys.length ? { value: keys[i++], done: false } : { value: undefined, done: true };
    } };
    it[Symbol.iterator] = function () { return it; };
    return it;
  };
  FormDataShim.prototype.values = function () {
    var vals = this._pairs.map(function (p) { return p[1]; }), i = 0;
    var it = { next: function () {
      return i < vals.length ? { value: vals[i++], done: false } : { value: undefined, done: true };
    } };
    it[Symbol.iterator] = function () { return it; };
    return it;
  };
  FormDataShim.prototype[Symbol.iterator] = function () { return this.entries(); };
  if (typeof G.FormData !== 'function') G.FormData = FormDataShim;

  function bodyBytes(body) {
    if (body === null || body === undefined) return [];
    if (typeof body === 'string') return utf8Encode(body);
    if (body instanceof BlobShim) return body._bytes.slice();
    if (body instanceof NodeURLSearchParams) return utf8Encode(body.toString());
    return bytesOf(body);
  }
  function ResponseShim(body, init) {
    init = init || {};
    this._bytes = bodyBytes(body);
    this.status = init.status === undefined ? 200 : init.status;
    this.statusText = init.statusText || HTTP_STATUS[this.status] || '';
    this.ok = this.status >= 200 && this.status < 300;
    this.headers = new HeadersShim(init.headers);
    this.url = init.url || '';
    this.redirected = false;
    this.type = 'default';
    this.bodyUsed = false;
    this.body = null;
  }
  ResponseShim.prototype.text = function () {
    this.bodyUsed = true;
    return Promise.resolve(utf8Decode(this._bytes));
  };
  ResponseShim.prototype.json = function () {
    this.bodyUsed = true;
    var text = utf8Decode(this._bytes);
    return Promise.resolve().then(function () { return JSON.parse(text); });
  };
  ResponseShim.prototype.arrayBuffer = function () {
    this.bodyUsed = true;
    return Promise.resolve(new Uint8Array(this._bytes).buffer);
  };
  ResponseShim.prototype.blob = function () {
    this.bodyUsed = true;
    var blob = new BlobShim([]);
    blob._bytes = this._bytes.slice();
    blob.size = blob._bytes.length;
    blob.type = this.headers.get('content-type') || '';
    return Promise.resolve(blob);
  };
  ResponseShim.prototype.bytes = function () {
    this.bodyUsed = true;
    return Promise.resolve(new Uint8Array(this._bytes));
  };
  ResponseShim.prototype.clone = function () {
    var copy = new ResponseShim(null, { status: this.status,
      statusText: this.statusText, headers: this.headers, url: this.url });
    copy._bytes = this._bytes.slice();
    return copy;
  };
  ResponseShim.json = function (data, init) {
    init = init || {};
    var headers = new HeadersShim(init.headers);
    if (!headers.has('content-type')) headers.set('content-type', 'application/json');
    return new ResponseShim(JSON.stringify(data),
      { status: init.status, statusText: init.statusText, headers: headers });
  };
  ResponseShim.redirect = function (url, status) {
    return new ResponseShim(null, { status: status || 302, headers: { location: String(url) } });
  };
  ResponseShim.error = function () {
    var r = new ResponseShim(null, { status: 0 });
    r.type = 'error';
    r.ok = false;
    return r;
  };
  if (typeof G.Response !== 'function') G.Response = ResponseShim;
  function RequestShim(input, init) {
    init = init || {};
    if (input instanceof RequestShim) {
      this.url = input.url;
      this.method = init.method || input.method;
      this.headers = new HeadersShim(init.headers || input.headers);
      this._bytes = init.body !== undefined ? bodyBytes(init.body) : input._bytes.slice();
      this.signal = init.signal || input.signal;
    } else {
      this.url = String(input && input.href ? input.href : input);
      this.method = String(init.method || 'GET').toUpperCase();
      this.headers = new HeadersShim(init.headers);
      this._bytes = bodyBytes(init.body);
      this.signal = init.signal || null;
    }
    this.bodyUsed = false;
    this.body = null;
    this.credentials = init.credentials || 'same-origin';
    this.mode = init.mode || 'cors';
    this.cache = init.cache || 'default';
    this.redirect = init.redirect || 'follow';
    this.referrer = init.referrer || '';
  }
  RequestShim.prototype.text = function () {
    this.bodyUsed = true;
    return Promise.resolve(utf8Decode(this._bytes));
  };
  RequestShim.prototype.json = function () {
    this.bodyUsed = true;
    var text = utf8Decode(this._bytes);
    return Promise.resolve().then(function () { return JSON.parse(text); });
  };
  RequestShim.prototype.arrayBuffer = function () {
    this.bodyUsed = true;
    return Promise.resolve(new Uint8Array(this._bytes).buffer);
  };
  RequestShim.prototype.blob = function () {
    this.bodyUsed = true;
    var blob = new BlobShim([]);
    blob._bytes = this._bytes.slice();
    blob.size = blob._bytes.length;
    return Promise.resolve(blob);
  };
  RequestShim.prototype.clone = function () { return new RequestShim(this); };
  if (typeof G.Request !== 'function') G.Request = RequestShim;

  /* web streams (minimal) */
  function ReadableStreamShim(underlyingSource, strategy) {
    var self = this;
    this._queue = [];
    this._waiters = [];
    this._closed = false;
    this._error = null;
    this.locked = false;
    var controller = {
      enqueue: function (chunk) {
        if (self._waiters.length) {
          self._waiters.shift().resolve({ value: chunk, done: false });
        } else self._queue.push(chunk);
      },
      close: function () {
        self._closed = true;
        while (self._waiters.length) {
          self._waiters.shift().resolve({ value: undefined, done: true });
        }
      },
      error: function (err) {
        self._error = err;
        self._closed = true;
        while (self._waiters.length) self._waiters.shift().reject(err);
      },
      get desiredSize() { return 1; }
    };
    this._controller = controller;
    if (underlyingSource && typeof underlyingSource.start === 'function') {
      try {
        var result = underlyingSource.start(controller);
        if (result && typeof result.catch === 'function') {
          result.catch(function (e) { controller.error(e); });
        }
      } catch (e) { controller.error(e); }
    }
    this._pull = underlyingSource && underlyingSource.pull;
    this._cancel = underlyingSource && underlyingSource.cancel;
  }
  ReadableStreamShim.prototype.getReader = function () {
    var self = this;
    this.locked = true;
    return {
      read: function () {
        if (self._queue.length) {
          return Promise.resolve({ value: self._queue.shift(), done: false });
        }
        if (self._error) return Promise.reject(self._error);
        if (self._closed) return Promise.resolve({ value: undefined, done: true });
        if (self._pull) {
          try {
            var r = self._pull(self._controller);
            if (r && typeof r.catch === 'function') {
              r.catch(function (e) { self._controller.error(e); });
            }
          } catch (e) { self._controller.error(e); }
          if (self._queue.length) {
            return Promise.resolve({ value: self._queue.shift(), done: false });
          }
          if (self._closed) return Promise.resolve({ value: undefined, done: true });
        }
        return new Promise(function (resolve, reject) {
          self._waiters.push({ resolve: resolve, reject: reject });
        });
      },
      cancel: function (reason) {
        self._closed = true;
        if (self._cancel) return Promise.resolve(self._cancel(reason));
        return Promise.resolve();
      },
      releaseLock: function () { self.locked = false; },
      get closed() { return Promise.resolve(); }
    };
  };
  ReadableStreamShim.prototype.cancel = function (reason) {
    this._closed = true;
    if (this._cancel) return Promise.resolve(this._cancel(reason));
    return Promise.resolve();
  };
  ReadableStreamShim.prototype.tee = notImpl('ReadableStream.tee');
  ReadableStreamShim.prototype.pipeTo = notImpl('ReadableStream.pipeTo');
  ReadableStreamShim.prototype.pipeThrough = notImpl('ReadableStream.pipeThrough');
  ReadableStreamShim.prototype[Symbol.asyncIterator] = function () {
    var reader = this.getReader();
    return {
      next: function () { return reader.read(); },
      return: function () {
        return reader.cancel().then(function () { return { value: undefined, done: true }; });
      },
      [Symbol.asyncIterator]: function () { return this; }
    };
  };
  function WritableStreamShim(underlyingSink, strategy) {
    var self = this;
    this.locked = false;
    this._sink = underlyingSink || {};
    this._closed = false;
    this._error = null;
    var controller = {
      error: function (err) { self._error = err; },
      get desiredSize() { return 1; }
    };
    this._controller = controller;
    if (typeof this._sink.start === 'function') {
      try { this._sink.start(controller); } catch (e) { this._error = e; }
    }
  }
  WritableStreamShim.prototype.getWriter = function () {
    var self = this;
    this.locked = true;
    return {
      write: function (chunk) {
        if (self._error) return Promise.reject(self._error);
        if (typeof self._sink.write === 'function') {
          return Promise.resolve().then(function () {
            return self._sink.write(chunk, self._controller);
          });
        }
        return Promise.resolve();
      },
      close: function () {
        self._closed = true;
        if (typeof self._sink.close === 'function') {
          return Promise.resolve().then(function () { return self._sink.close(); });
        }
        return Promise.resolve();
      },
      abort: function (reason) {
        self._closed = true;
        if (typeof self._sink.abort === 'function') {
          return Promise.resolve().then(function () { return self._sink.abort(reason); });
        }
        return Promise.resolve();
      },
      releaseLock: function () { self.locked = false; },
      get ready() { return Promise.resolve(); },
      get closed() { return Promise.resolve(); },
      get desiredSize() { return 1; }
    };
  };
  WritableStreamShim.prototype.close = function () {
    return this.getWriter().close();
  };
  WritableStreamShim.prototype.abort = function (reason) {
    return this.getWriter().abort(reason);
  };
  function TransformStreamShim(transformer) {
    transformer = transformer || {};
    var readableController = null;
    this.readable = new ReadableStreamShim({
      start: function (controller) { readableController = controller; }
    });
    var writableController = null;
    this.writable = new WritableStreamShim({
      start: function (controller) {
        writableController = controller;
        if (typeof transformer.start === 'function') {
          transformer.start({
            enqueue: function (chunk) { readableController.enqueue(chunk); },
            terminate: function () { readableController.close(); },
            error: function (err) { readableController.error(err); },
            get desiredSize() { return 1; }
          });
        }
      },
      write: function (chunk) {
        var transformController = {
          enqueue: function (c) { readableController.enqueue(c); },
          terminate: function () { readableController.close(); },
          error: function (err) { readableController.error(err); },
          get desiredSize() { return 1; }
        };
        if (typeof transformer.transform === 'function') {
          return transformer.transform(chunk, transformController);
        }
        readableController.enqueue(chunk);
        return undefined;
      },
      close: function () {
        var transformController = {
          enqueue: function (c) { readableController.enqueue(c); },
          terminate: function () { readableController.close(); },
          error: function (err) { readableController.error(err); },
          get desiredSize() { return 1; }
        };
        var done = function () { readableController.close(); };
        if (typeof transformer.flush === 'function') {
          return Promise.resolve(transformer.flush(transformController)).then(done);
        }
        done();
        return undefined;
      },
      abort: function (err) { readableController.error(err); }
    });
  }
  if (typeof G.ReadableStream !== 'function') G.ReadableStream = ReadableStreamShim;
  if (typeof G.WritableStream !== 'function') G.WritableStream = WritableStreamShim;
  if (typeof G.TransformStream !== 'function') G.TransformStream = TransformStreamShim;
  if (typeof G.TextEncoderStream !== 'function') {
    G.TextEncoderStream = function TextEncoderStream() {
      var stream = new TransformStreamShim({
        transform: function (chunk, controller) {
          controller.enqueue(new NodeTextEncoder().encode(String(chunk)));
        }
      });
      this.readable = stream.readable;
      this.writable = stream.writable;
      this.encoding = 'utf-8';
    };
  }
  if (typeof G.TextDecoderStream !== 'function') {
    G.TextDecoderStream = function TextDecoderStream(label) {
      var decoder = new NodeTextDecoder(label);
      var stream = new TransformStreamShim({
        transform: function (chunk, controller) {
          controller.enqueue(decoder.decode(chunk));
        }
      });
      this.readable = stream.readable;
      this.writable = stream.writable;
      this.encoding = decoder.encoding;
    };
  }
  if (typeof G.CompressionStream !== 'function') {
    G.CompressionStream = function () { throw zhError('当前引擎不支持 CompressionStream'); };
  }
  if (typeof G.DecompressionStream !== 'function') {
    G.DecompressionStream = function () { throw zhError('当前引擎不支持 DecompressionStream'); };
  }
  if (typeof G.DOMException !== 'function') {
    G.DOMException = function DOMException(message, name) {
      Error.call(this, message || '');
      this.message = message || '';
      this.name = name || 'Error';
      this.code = 0;
    };
    G.DOMException.prototype = Object.create(Error.prototype);
  }

  /* document.createElement('a') must parse URLs (axios isSameOrigin) */
  if (isObj(G.document)) {
    function makeElement(tag) {
      var el = {
        tagName: String(tag || 'div').toUpperCase(),
        nodeName: String(tag || 'div').toUpperCase(),
        nodeType: 1,
        style: {},
        dataset: {},
        children: [],
        childNodes: [],
        attributes: {},
        textContent: '',
        innerHTML: '',
        className: '',
        id: '',
        classList: {
          add: noop, remove: noop, toggle: function () { return false; },
          contains: function () { return false; }
        },
        setAttribute: function (name, value) {
          el.attributes[name] = String(value);
          if (name === 'id') el.id = String(value);
          if (name === 'class') el.className = String(value);
        },
        getAttribute: function (name) {
          return Object.prototype.hasOwnProperty.call(el.attributes, name)
            ? el.attributes[name] : null;
        },
        hasAttribute: function (name) {
          return Object.prototype.hasOwnProperty.call(el.attributes, name);
        },
        removeAttribute: function (name) { delete el.attributes[name]; },
        appendChild: function (child) { el.children.push(child); el.childNodes.push(child); return child; },
        removeChild: function (child) {
          el.children = el.children.filter(function (c) { return c !== child; });
          el.childNodes = el.childNodes.filter(function (c) { return c !== child; });
          return child;
        },
        insertBefore: function (child) { el.children.push(child); return child; },
        addEventListener: noop,
        removeEventListener: noop,
        dispatchEvent: function () { return true; },
        querySelector: function () { return null; },
        querySelectorAll: function () { return []; },
        getElementsByTagName: function () { return []; },
        cloneNode: function () { return makeElement(tag); },
        focus: noop, blur: noop, click: noop, remove: noop
      };
      return el;
    }
    function makeAnchor() {
      var el = makeElement('a');
      var parsed = null;
      function setHref(value) {
        var base = G.location && G.location.href ? G.location.href : 'https://localhost/';
        try { parsed = new NodeURL(String(value), base); }
        catch (e) { parsed = new NodeURL(base); }
        el.attributes.href = parsed.href;
      }
      el.setAttribute = function (name, value) {
        if (name === 'href') { setHref(value); return; }
        el.attributes[name] = String(value);
      };
      ['href', 'protocol', 'host', 'hostname', 'port', 'pathname',
       'search', 'hash', 'origin', 'username', 'password'].forEach(function (prop) {
        Object.defineProperty(el, prop, {
          get: function () {
            if (!parsed) setHref('');
            return parsed[prop];
          },
          set: function (value) {
            if (!parsed) setHref('');
            if (prop === 'href') { setHref(value); return; }
            parsed[prop] = value;
            if (prop === 'host' || prop === 'hostname' || prop === 'port') {
              parsed.host = parsed.hostname + (parsed.port ? ':' + parsed.port : '');
            }
          },
          enumerable: true
        });
      });
      el.toString = function () { return el.href; };
      return el;
    }
    var origCreateElement = G.document.createElement;
    G.document.createElement = function (tag) {
      var name = String(tag || '').toLowerCase();
      if (name === 'a' || name === 'area') return makeAnchor();
      return makeElement(name || 'div');
    };
    G.document.createElementNS = function (ns, tag) {
      return G.document.createElement(tag);
    };
    if (!G.document.location) G.document.location = G.location;
    if (!G.document.URL) G.document.URL = G.location ? G.location.href : 'https://localhost/';
    if (!G.document.documentURI) G.document.documentURI = G.document.URL;
    if (!G.document.readyState) G.document.readyState = 'complete';
    if (typeof G.document.addEventListener !== 'function') G.document.addEventListener = noop;
    if (typeof G.document.removeEventListener !== 'function') G.document.removeEventListener = noop;
  }

  /* ---------- remaining core modules ---------- */
  var timersModule = {
    setTimeout: setTimeoutShim,
    clearTimeout: clearTimerShim,
    setInterval: setIntervalShim,
    clearInterval: clearTimerShim,
    setImmediate: setImmediateShim,
    clearImmediate: clearImmediateShim
  };
  timersModule.default = timersModule;
  var timersPromisesModule = {
    setTimeout: function (delay, value, options) {
      return new Promise(function (resolve, reject) {
        if (options && options.signal && options.signal.aborted) {
          reject(options.signal.reason || zhError('操作已取消'));
          return;
        }
        var timer = setTimeoutShim(function () { resolve(value); }, delay);
        if (options && options.signal && options.signal.addEventListener) {
          options.signal.addEventListener('abort', function () {
            clearTimerShim(timer);
            reject(options.signal.reason || zhError('操作已取消'));
          }, { once: true });
        }
      });
    },
    setInterval: function (delay, value) {
      var count = 0;
      return {
        [Symbol.asyncIterator]: function () {
          return {
            next: function () {
              return new Promise(function (resolve) {
                setTimeoutShim(function () {
                  resolve({ value: value, done: false });
                }, delay);
              });
            },
            return: function () {
              return Promise.resolve({ value: undefined, done: true });
            }
          };
        }
      };
    },
    setImmediate: function (value) {
      return new Promise(function (resolve) {
        setImmediateShim(function () { resolve(value); });
      });
    },
    scheduler: {
      wait: function (delay, options) {
        return timersPromisesModule.setTimeout(delay, undefined, options);
      },
      yield: function () {
        return new Promise(function (resolve) { setImmediateShim(resolve); });
      }
    }
  };
  timersPromisesModule.default = timersPromisesModule;

  var perfHooksModule = {
    performance: G.performance,
    PerformanceObserver: function PerformanceObserver(cb) {
      this._cb = cb;
      this.observe = noop;
      this.disconnect = noop;
      this.takeRecords = function () { return []; };
    },
    PerformanceEntry: function PerformanceEntry() {},
    PerformanceMark: function PerformanceMark() {},
    PerformanceMeasure: function PerformanceMeasure() {},
    PerformanceResourceTiming: function PerformanceResourceTiming() {},
    monitorEventLoopDelay: notImpl('perf_hooks.monitorEventLoopDelay'),
    eventLoopUtilization: function () { return { idle: 0, active: 0, utilization: 0 }; },
    constants: {}
  };
  perfHooksModule.default = perfHooksModule;

  function ModuleShim(id, parent) {
    this.id = id || '';
    this.path = pathPosix.dirname(this.id || '/index.js');
    this.exports = {};
    this.filename = this.id || null;
    this.loaded = false;
    this.children = [];
    this.parent = parent || null;
    this.paths = [];
  }
  var builtinModuleNames = [
    'assert', 'async_hooks', 'buffer', 'child_process', 'cluster', 'console',
    'constants', 'crypto', 'dgram', 'diagnostics_channel', 'dns', 'domain',
    'events', 'fs', 'http', 'http2', 'https', 'inspector', 'module', 'net',
    'os', 'path', 'perf_hooks', 'process', 'punycode', 'querystring',
    'readline', 'repl', 'stream', 'string_decoder', 'sys', 'timers', 'tls',
    'trace_events', 'tty', 'url', 'util', 'v8', 'vm', 'worker_threads', 'zlib'
  ];
  ModuleShim.builtinModules = builtinModuleNames.concat(
    builtinModuleNames.map(function (n) { return 'node:' + n; }));
  ModuleShim.createRequire = function () { return nodeRequire; };
  ModuleShim._nodeModulePaths = function () { return []; };
  ModuleShim._resolveFilename = function (request) { return request; };
  ModuleShim._load = function (request) { return nodeRequire(request); };
  ModuleShim.wrap = function (script) {
    return '(function (exports, require, module, __filename, __dirname) { ' + script + '\n});';
  };
  ModuleShim.wrapper = ['(function (exports, require, module, __filename, __dirname) { ', '\n});'];
  ModuleShim.globalPaths = [];
  ModuleShim.prototype.require = function (id) { return nodeRequire(id); };
  ModuleShim.prototype.load = notImpl('Module.prototype.load');
  ModuleShim.prototype._compile = notImpl('Module.prototype._compile');
  var moduleModule = ModuleShim;
  moduleModule.Module = ModuleShim;
  moduleModule.createRequire = ModuleShim.createRequire;
  moduleModule.builtinModules = ModuleShim.builtinModules;
  moduleModule.default = moduleModule;

  var bufferModule = {
    Buffer: NodeBuffer,
    constants: { MAX_LENGTH: 2147483647, MAX_STRING_LENGTH: 536870888 },
    kMaxLength: 2147483647,
    kStringMaxLength: 536870888,
    SlowBuffer: function (size) { return NodeBuffer.allocUnsafe(size); },
    transcode: notImpl('buffer.transcode'),
    isAscii: function (input) {
      return bytesOf(input).every(function (b) { return b < 128; });
    },
    isUtf8: function (input) {
      var bytes = bytesOf(input);
      var decoded = utf8Decode(bytes);
      return utf8Encode(decoded).length === bytes.length;
    },
    resolveObjectURL: notImpl('buffer.resolveObjectURL'),
    Blob: BlobShim,
    File: G.File,
    atob: G.atob,
    btoa: G.btoa
  };
  bufferModule.default = bufferModule;

  var consoleModule = G.console;
  var processModule = proc;
  var domainModule = {
    create: function () {
      var domain = new EventEmitter();
      domain.members = [];
      domain.run = function (fn) {
        return fn.apply(null, Array.prototype.slice.call(arguments, 1));
      };
      domain.bind = function (fn) { return fn; };
      domain.intercept = function (fn) {
        return function (err) {
          if (err) { domain.emit('error', err); return; }
          return fn.apply(null, Array.prototype.slice.call(arguments, 1));
        };
      };
      domain.add = function (emitter) { domain.members.push(emitter); };
      domain.remove = function (emitter) {
        domain.members = domain.members.filter(function (m) { return m !== emitter; });
      };
      domain.dispose = noop;
      domain.enter = noop;
      domain.exit = noop;
      return domain;
    },
    Domain: function Domain() { return domainModule.create(); }
  };
  domainModule.default = domainModule;

  var punycodeModule = {
    version: '2.3.0',
    encode: function (s) {
      if (/[^\x00-\x7F]/.test(String(s))) throw zhError('当前引擎不支持 punycode 编码');
      return String(s);
    },
    decode: function (s) { return String(s); },
    toASCII: function (d) {
      d = String(d);
      if (/[^\x00-\x7F]/.test(d)) throw zhError('当前引擎不支持国际化域名转码');
      return d;
    },
    toUnicode: function (d) { return String(d); },
    ucs2: {
      decode: function (s) {
        var out = [];
        for (var i = 0; i < String(s).length; i++) out.push(String(s).charCodeAt(i));
        return out;
      },
      encode: function (arr) {
        return arr.map(function (c) { return String.fromCharCode(c); }).join('');
      }
    }
  };
  punycodeModule.default = punycodeModule;

  var childProcessModule = {
    exec: notImpl('child_process.exec'),
    execFile: notImpl('child_process.execFile'),
    execSync: notImpl('child_process.execSync'),
    execFileSync: notImpl('child_process.execFileSync'),
    spawn: notImpl('child_process.spawn'),
    spawnSync: notImpl('child_process.spawnSync'),
    fork: notImpl('child_process.fork'),
    ChildProcess: function ChildProcess() {}
  };
  childProcessModule.default = childProcessModule;

  var clusterModule = {
    isPrimary: true, isMaster: true, isWorker: false,
    workers: {}, settings: {}, schedulingPolicy: 2,
    fork: notImpl('cluster.fork'),
    disconnect: function (cb) { if (cb) Promise.resolve().then(cb); },
    setupPrimary: noop, setupMaster: noop,
    Worker: function Worker() {}
  };
  clusterModule.default = clusterModule;

  var vmModule = {
    Script: function Script() { throw zhError('当前引擎不支持 vm.Script'); },
    createContext: function (sandbox) { return sandbox || {}; },
    isContext: function () { return false; },
    runInThisContext: function (code) { return (0, eval)(String(code)); },
    runInContext: notImpl('vm.runInContext'),
    runInNewContext: notImpl('vm.runInNewContext'),
    compileFunction: notImpl('vm.compileFunction'),
    measureMemory: notImpl('vm.measureMemory'),
    constants: { USE_MAIN_CONTEXT_DEFAULT_LOADER: 0 }
  };
  vmModule.default = vmModule;

  var v8Module = {
    getHeapStatistics: function () {
      return { total_heap_size: 0, total_heap_size_executable: 0,
               total_physical_size: 0, total_available_size: 0,
               used_heap_size: 0, heap_size_limit: 33554432,
               malloced_memory: 0, external_memory: 0 };
    },
    getHeapSpaceStatistics: function () { return []; },
    getHeapCodeStatistics: function () { return {}; },
    setFlagsFromString: noop,
    serialize: notImpl('v8.serialize'),
    deserialize: notImpl('v8.deserialize'),
    Serializer: notImpl('v8.Serializer'),
    Deserializer: notImpl('v8.Deserializer'),
    DefaultSerializer: notImpl('v8.DefaultSerializer'),
    DefaultDeserializer: notImpl('v8.DefaultDeserializer'),
    writeHeapSnapshot: notImpl('v8.writeHeapSnapshot'),
    takeCoverage: noop,
    stopCoverage: noop,
    cachedDataVersionTag: function () { return 0; },
    promiseHooks: { onInit: noop, onSettled: noop, onBefore: noop, onAfter: noop },
    startupSnapshot: { isBuildingSnapshot: function () { return false; },
                       addSerializeCallback: noop, addDeserializeCallback: noop }
  };
  v8Module.default = v8Module;

  var readlineModule = {
    createInterface: notImpl('readline.createInterface'),
    clearLine: function (stream, dir, cb) { if (cb) cb(); return true; },
    clearScreenDown: function (stream, cb) { if (cb) cb(); return true; },
    cursorTo: function (stream, x, y, cb) {
      if (typeof y === 'function') cb = y;
      if (cb) cb();
      return true;
    },
    moveCursor: function (stream, dx, dy, cb) { if (cb) cb(); return true; },
    emitKeypressEvents: noop,
    Interface: function Interface() {}
  };
  readlineModule.default = readlineModule;
  readlineModule.promises = {
    createInterface: notImpl('readline.promises.createInterface')
  };

  var dgramModule = {
    createSocket: notImpl('dgram.createSocket'),
    Socket: function Socket() {}
  };
  dgramModule.default = dgramModule;

  var inspectorModule = {
    open: noop, close: noop, url: function () { return undefined; },
    Session: function Session() {
      this.connect = noop; this.disconnect = noop;
      this.post = function (method, params, cb) {
        if (typeof params === 'function') cb = params;
        if (cb) cb(zhError('当前引擎不支持 inspector'));
      };
    },
    console: G.console,
    Network: { requestWillBeSent: noop, responseReceived: noop, loadingFinished: noop, loadingFailed: noop }
  };
  inspectorModule.default = inspectorModule;

  var traceEventsModule = {
    createTracing: function () {
      return { enable: noop, disable: noop, enabled: false, categories: '' };
    },
    getEnabledCategories: function () { return ''; }
  };
  traceEventsModule.default = traceEventsModule;

  var constantsModule = Object.assign({}, osModule.constants, fsModule.constants);
  constantsModule.default = constantsModule;

  var streamWebModule = {
    ReadableStream: ReadableStreamShim,
    WritableStream: WritableStreamShim,
    TransformStream: TransformStreamShim,
    TextEncoderStream: G.TextEncoderStream,
    TextDecoderStream: G.TextDecoderStream,
    ByteLengthQueuingStrategy: function (options) {
      this.highWaterMark = options && options.highWaterMark;
      this.size = function (chunk) { return chunk && chunk.byteLength ? chunk.byteLength : 1; };
    },
    CountQueuingStrategy: function (options) {
      this.highWaterMark = options && options.highWaterMark;
      this.size = function () { return 1; };
    },
    CompressionStream: G.CompressionStream,
    DecompressionStream: G.DecompressionStream
  };
  streamWebModule.default = streamWebModule;

  var moduleRegistry = {
    assert: assertModule,
    'assert/strict': assertStrictModule,
    async_hooks: asyncHooksModule,
    buffer: bufferModule,
    child_process: childProcessModule,
    cluster: clusterModule,
    console: consoleModule,
    constants: constantsModule,
    crypto: cryptoModule,
    dgram: dgramModule,
    diagnostics_channel: diagnosticsChannelModule,
    dns: dnsModule,
    'dns/promises': dnsModule.promises,
    domain: domainModule,
    events: EventEmitter,
    fs: fsModule,
    'fs/promises': fsModule.promises,
    http: httpModule,
    http2: http2Module,
    https: httpsModule,
    inspector: inspectorModule,
    module: moduleModule,
    net: netModule,
    os: osModule,
    path: pathModule,
    'path/posix': pathPosix,
    'path/win32': pathWin32,
    perf_hooks: perfHooksModule,
    process: processModule,
    punycode: punycodeModule,
    querystring: querystringModule,
    readline: readlineModule,
    'readline/promises': readlineModule.promises,
    repl: { start: notImpl('repl.start') },
    stream: streamModule,
    'stream/promises': streamModule.promises,
    'stream/web': streamWebModule,
    'stream/consumers': {
      arrayBuffer: function (stream) {
        return collectStream(stream).then(function (buf) {
          return new Uint8Array(buf).buffer;
        });
      },
      blob: function (stream) {
        return collectStream(stream).then(function (buf) {
          var blob = new BlobShim([]);
          blob._bytes = bytesOf(buf);
          blob.size = blob._bytes.length;
          return blob;
        });
      },
      buffer: function (stream) { return collectStream(stream); },
      json: function (stream) {
        return collectStream(stream).then(function (buf) {
          return JSON.parse(buf.toString('utf8'));
        });
      },
      text: function (stream) {
        return collectStream(stream).then(function (buf) { return buf.toString('utf8'); });
      }
    },
    string_decoder: stringDecoderModule,
    sys: utilModule,
    timers: timersModule,
    'timers/promises': timersPromisesModule,
    tls: tlsModule,
    trace_events: traceEventsModule,
    tty: ttyModule,
    url: urlModule,
    util: utilModule,
    'util/types': utilTypes,
    v8: v8Module,
    vm: vmModule,
    worker_threads: workerThreadsModule,
    zlib: zlibModule,
    _stream_readable: Readable,
    _stream_writable: Writable,
    _stream_duplex: Duplex,
    _stream_transform: Transform,
    _stream_passthrough: PassThrough,
    _http_agent: HttpAgent,
    _http_client: ClientRequest,
    _http_server: NetServer,
    _http_incoming: IncomingMessage,
    _http_outgoing: ServerResponse,
    _http_common: { methods: HTTP_METHODS, STATUS_CODES: HTTP_STATUS },
    _tls_common: {},
    _tls_wrap: { TLSSocket: TLSSocket },
    _net: netModule,
    _events: EventEmitter
  };
  function collectStream(stream) {
    return new Promise(function (resolve, reject) {
      var chunks = [];
      stream.on('data', function (chunk) { chunks.push(bytesOf(chunk)); });
      stream.once('end', function () {
        resolve(NodeBuffer.concat(chunks.map(function (c) { return NodeBuffer.from(c); })));
      });
      stream.once('error', reject);
    });
  }
  var requireCache = Object.create(null);
  function nodeRequire(name) {
    var mod = String(name || '');
    var key = mod.indexOf('node:') === 0 ? mod.slice(5) : mod;
    if (Object.prototype.hasOwnProperty.call(moduleRegistry, key)) {
      if (!requireCache[key]) {
        requireCache[key] = { exports: moduleRegistry[key] };
      }
      return moduleRegistry[key];
    }
    if (prevRequire) return prevRequire(mod);
    throw zhError('当前引擎没有 ' + mod + ' 这个模块');
  }
  nodeRequire.cache = requireCache;
  nodeRequire.resolve = function (name) {
    var key = String(name).indexOf('node:') === 0 ? String(name).slice(5) : String(name);
    if (Object.prototype.hasOwnProperty.call(moduleRegistry, key)) return 'node:' + key;
    throw zhError('当前引擎没有 ' + name + ' 这个模块');
  };
  nodeRequire.main = G.module;
  nodeRequire.extensions = {};
  G.require = nodeRequire;
  if (G.module && typeof G.module === 'object') {
    G.module.require = nodeRequire;
  }
})();

''';

/// 选站扫描片段（驱动与枚举共用）：扫 globalThis 一层属性 +
/// module.exports 及其一层属性，认 {meta, api} 形态。
const String _pickSitesJs = r"""
  function isSite(v){
    try {
      return !!v && typeof v === 'object' && v.meta && typeof v.api === 'function';
    } catch (e) { return false; }
  }
  function collectSites(){
    var found = [];
    var seen = [];
    function consider(v){
      if (!isSite(v) || seen.indexOf(v) >= 0) return;
      seen.push(v);
      found.push(v);
    }
    try { consider(globalThis); } catch (e) {}
    var roots = [globalThis];
    try {
      if (typeof module !== 'undefined' && module && module.exports) {
        roots.push(module.exports);
      }
    } catch (e) {}
    for (var r = 0; r < roots.length; r++) {
      consider(roots[r]);
      var names = [];
      try { names = Object.getOwnPropertyNames(roots[r]); } catch (e) { names = []; }
      for (var i = 0; i < names.length; i++) {
        try { consider(roots[r][names[i]]); } catch (e) {}
      }
    }
    return found;
  }
  function siteKeyOf(v){
    try { return String((v.meta && v.meta.key) || ''); } catch (e) { return ''; }
  }
""";

/// Node 兼容层全量垫片（Buffer/process/module/exports/require 核心
/// 模块子集），供普通 JS 片源入口复用：Node 风格源（require/
/// module.exports）拼在用户脚本之前即可在 QuickJS 桥里跑，不必
/// 真 Node 运行时（体积数十 MB 且与现有 QuickJS 重复）。
const String nodeCompatPrelude = '$_prelude\n$_nodeShims';

/// 脚本是否 Node 风格（用了 require/module.exports/Buffer/process）。
bool isNodeStyleScript(String script) =>
    RegExp(
      r'\brequire\s*\(|\bmodule\s*\.\s*exports\b|\bexports\s*\.|\bBuffer\s*\.|\bprocess\s*\.',
    ).hasMatch(script);

/// 建 CatVod 路由调用的驱动脚本。
///
/// [siteKey] 为接口里的 `meta.key`（一个文件打多个站时用来挑）；
/// [route] 是 `app.post` 注册的路径；[body] 是请求体（TVBox 那边是 JSON）。
/// 结果经原生桥的 setResult 回传（async IIFE 的 return 是 Promise，
/// 原生 JSON 序列化只会得到 {}，此前驱动尾 return 是回传缺口）。
String buildCatVodDriverScript({
  required String script,
  required String siteKey,
  required String route,
  Map<String, dynamic> body = const {},
  bool withPrelude = true,
}) {
  final key = jsonEncode(siteKey);
  final path = jsonEncode(route);
  final payload = jsonEncode(body);
  return '''
${withPrelude ? _prelude : ''}
${withPrelude ? _nodeShims : ''}
$script
;(async function(){
$_pickSitesJs
  var sites = collectSites();
  var site = null;
  for (var i = 0; i < sites.length; i++) {
    if (!$key || siteKeyOf(sites[i]) === $key) { site = sites[i]; break; }
  }
  if (!site) {
    var known = sites.map(siteKeyOf).join(',');
    throw new Error('接口里找不到站点：' + $key +
      '（已枚举 ' + sites.length + ' 站：' + known + '）');
  }
  var routes = {};
  var app = {
    post: function(p, f){ routes[p] = f; return app; },
    get: function(p, f){ routes[p] = f; return app; },
    all: function(p, f){ routes[p] = f; return app; },
    use: function(){ return app; },
    redirect: function(){ return app; },
    config: {},
    site: siteKeyOf(site)
  };
  // 部分打包站用 req.server.db / api(app, {db}) / server.messageToDart
  // （jable 演员筛选、qrcode 配置页、liveSource）：注入最小 stub，
  // db 先回空不持久，相关功能降级不崩。
  var db = {
    getData: async function(){ return null; },
    push: async function(){}
  };
  await site.api(app, { db: db });
  var handler = routes[$path];
  if (typeof handler !== 'function') {
    var knownRoutes = Object.keys(routes).join(',');
    throw new Error('接口没有注册 ' + $path + '（已注册：' + knownRoutes + '）');
  }
  var req = {
    body: $payload,
    query: {},
    params: {},
    headers: {},
    method: 'POST',
    url: $path,
    server: {
      db: db,
      messageToDart: async function(){},
      address: function(){ return { port: 0 }; }
    }
  };
  var res = await handler(req);
  setResult(res === undefined ? {} : res);
})().catch(function(e){
  // async 抛错是 rejected promise，原生桥泵队列不回传、只会得到 {}：
  // 必须自己 catch 经 setResult 带诊断，Dart 侧见 __jsError 抛错。
  setResult({ __jsError: String((e && e.message) || e) });
});
''';
}

/// 建站点枚举驱动脚本：整包加载后扫全部 {meta, api} 站点，
/// setResult 回传 [{key, name, type}]。导入时用真枚举对账静态抽取，
/// 加载失败抛错带诊断，不静默空。
String buildCatVodEnumerateScript({
  required String script,
  bool withPrelude = true,
}) {
  return '''
${withPrelude ? _prelude : ''}
${withPrelude ? _nodeShims : ''}
$script
;(function(){
$_pickSitesJs
  var sites = collectSites();
  var out = [];
  var seenKeys = {};
  for (var i = 0; i < sites.length; i++) {
    var meta = sites[i].meta || {};
    var k = String(meta.key || '');
    if (!k || seenKeys[k]) continue;
    seenKeys[k] = true;
    out.push({
      key: k,
      name: String(meta.name || k),
      type: typeof meta.type === 'number' ? meta.type : 3
    });
  }
  if (!out.length) {
    throw new Error('接口整包加载完成但没枚举到站点（无 meta/api 形态）');
  }
  setResult(out);
})();
''';
}

/// 调一次 CatVod 路由，返回解析后的 JSON（路径与经典 js 蜘蛛同一套解析）。
Future<Map<String, dynamic>> callCatVodRoute({
  required String script,
  required String siteKey,
  required String route,
  Map<String, dynamic> body = const {},
  int timeoutMs = 30000,
}) async {
  final driver = buildCatVodDriverScript(
    script: script,
    siteKey: siteKey,
    route: route,
    body: body,
  );
  final raw = await JsBridge.evalRaw(driver, timeoutMs: timeoutMs);
  final map = _asMap(raw);
  final jsError = map['__jsError'];
  if (jsError != null) {
    throw StateError('JS 执行失败：$jsError');
  }
  return map;
}

/// 整包加载枚举站点（导入对账用）。失败抛 StateError 带引擎诊断。
Future<List<Map<String, dynamic>>> enumerateCatVodSites({
  required String script,
  int timeoutMs = 60000,
}) async {
  final driver = buildCatVodEnumerateScript(script: script);
  final raw = await JsBridge.evalRaw(driver, timeoutMs: timeoutMs);
  if (raw is List) {
    return [
      for (final row in raw)
        if (row is Map) Map<String, dynamic>.from(row),
    ];
  }
  throw StateError('站点枚举回包形状不对：$raw');
}

Map<String, dynamic> _asMap(Object? raw) {
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is List) return {'list': raw};
  if (raw is String) {
    final text = raw.trim();
    if (text.isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(text);
    if (decoded is List) return {'list': decoded};
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  }
  return <String, dynamic>{};
}
