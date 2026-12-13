// 海阔吃瓜类规则分类解析（2026-12-13 用户截图小嘴吃瓜网）：
// 分类行/筛选行都在、列表暂无内容，官方 App 正常。
// 定根一：条目 col_type=pic_1_card 不在卡片白名单，整列被滤掉
// （18 条内置吃瓜规则里 5 条 pic_1_card 全空）。
// 定根二：fyAll 只代 fyclass，点地区/年份/排序行列表不变；
// 四行都是完整 category/ 路径互为备选，点哪行 fyAll 是哪行。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/hiker/haikuo_codec.dart';
import 'package:fqapp/hiker/haikuo_site_client.dart';

HaikuoRuleData _rule(Map<String, dynamic> map) {
  final program = HaikuoCodec.parseText(jsonEncode(map)).single;
  return HaikuoRuleData.tryParse(program)!;
}

void main() {
  final rule = _rule({
    'title': '小嘴吃瓜网',
    'type': 'video',
    'url': 'hiker://empty##/fyAll/fypage/',
    'col_type': 'pic_1_card',
    'class_name': '首页&吃瓜看戏',
    'class_url': 'page&category/800031',
    'area_name': '私拍流出',
    'area_url': 'category/800026',
    'year_name': '丝足物语',
    'year_url': 'category/800046',
    'sort_name': '伦理道德',
    'sort_url': 'category/800042',
    'find_rule': 'js:setResult([])',
  });

  test('fyAll 分类行：MY_URL 带 category id', () {
    expect(
      haikuoCatalogUrl(rule, 'category/800031', 1),
      'hiker://empty##/category/800031/1/',
    );
  });

  test('fyAll 筛选行：点地区/年份/排序 fyAll 跟着换', () {
    expect(
      haikuoCatalogUrl(
        rule,
        'category/800031',
        1,
        area: 'category/800026',
      ),
      'hiker://empty##/category/800026/1/',
    );
    expect(
      haikuoCatalogUrl(
        rule,
        'category/800031',
        2,
        year: 'category/800046',
      ),
      'hiker://empty##/category/800046/2/',
    );
    expect(
      haikuoCatalogUrl(
        rule,
        'category/800031',
        1,
        sort: 'category/800042',
      ),
      'hiker://empty##/category/800042/1/',
    );
  });

  test('pic_1_card 条目进列表不被滤掉', () {
    final items = haikuoMapCatalogItems([
      {
        'title': '一条吃瓜',
        'img': 'https://cdn.example.com/a.jpg',
        'desc': '吃瓜看戏',
        'url': 'https://api.example.com/Article/1@rule=js:\$.require("hiker://page/erji")',
        'col_type': 'pic_1_card',
      },
      {
        'title': '搜索',
        'url': 'hiker://empty',
        'col_type': 'input',
      },
    ], fromSearch: false);
    expect(items.length, 1);
    expect(items.single.title, '一条吃瓜');
  });
}
