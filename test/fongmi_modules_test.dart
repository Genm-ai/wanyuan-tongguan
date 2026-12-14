
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/js_bridge.dart';
import 'package:fqapp/services/js_catvod_runtime.dart';

void main() {
  group('Node.js 片源兼容层', () {
    test('Node 风格识别', () {
      expect(isNodeStyleScript("const x=require('crypto');"), isTrue);
      expect(isNodeStyleScript('module.exports={homeContent(){}}'), isTrue);
      expect(isNodeStyleScript('Buffer.from("a")'), isTrue);
      expect(isNodeStyleScript('function homeContent(){return {}}'), isFalse);
    });

    test('垫片含核心模块与 module/exports', () {
      for (final needle in [
        'globalThis.Buffer',
        'globalThis.process',
        'globalThis.require',
        'module.exports',
      ]) {
        expect(nodeCompatPrelude, contains(needle), reason: needle);
      }
    });

    test('驱动脚本从 module.exports 找函数', () {
      final driver = buildJsDriverScript(
        script: 'module.exports={homeContent(){return {list:[]}}}',
        operation: 'home',
      );
      expect(driver, contains('module.exports'));
      expect(driver, contains('exp[name]'));
    });
  });
}
