// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kikoeru_flutter/src/models/work.dart';
import 'package:kikoeru_flutter/src/providers/tag_catalog_provider.dart';
import 'package:kikoeru_flutter/src/utils/tag_search_matcher.dart';

Work _work({
  required int id,
  required String title,
  String? circle,
  List<Tag> tags = const [],
  List<Va> vas = const [],
}) => Work(
  id: id,
  title: title,
  circleId: 1,
  name: circle,
  tags: tags,
  vas: vas,
);

void main() {
  test('cross-language tag alias and multi-token search work across zh/ja/en', () {
    const item = TagCatalogItem(
      id: null,
      name: '耳かき',
      count: 100,
      localizedLabel: '掏耳',
    );
    expect(item.matches('耳かき', const Locale('zh')), isTrue);
    expect(item.matches('掏耳', const Locale('zh')), isTrue);
    expect(TagSearchMatcher.tagMatchesTarget(
      tagName: '耳かき',
      targetName: '掏耳',
    ), isTrue);
    expect(TagSearchMatcher.tagMatchesTarget(
      tagName: '掏耳',
      targetName: '耳かき',
    ), isTrue);
  });

  test('ParsedSearchQuery enforces keywords, included tags, and excluded tags simultaneously', () {
    final query = ParsedSearchQuery.parse(
      '猫娘 \$tag:掏耳\$ \$-tag:催眠\$ \$age:adult\$',
    );
    expect(query.keywords, ['猫娘']);
    expect(query.includedTags, ['掏耳']);
    expect(query.excludedTags, ['催眠']);
    expect(query.age, 'adult');
    expect(query.hasKeywords, isTrue);
    expect(query.hasExclusions, isTrue);

    final matchWork = _work(
      id: 1001,
      title: '温柔猫娘的深夜掏耳',
      tags: const [Tag(id: 1, name: '耳かき'), Tag(id: 2, name: 'バイノーラル')],
    );
    final missingKeyword = _work(
      id: 1002,
      title: '普通深夜掏耳',
      tags: const [Tag(id: 1, name: '耳かき')],
    );
    final missingTag = _work(
      id: 1003,
      title: '温柔猫娘的晚安',
      tags: const [Tag(id: 2, name: 'バイノーラル')],
    );
    final hitExcludedTag = _work(
      id: 1004,
      title: '温柔猫娘的催眠掏耳',
      tags: const [Tag(id: 1, name: '耳かき'), Tag(id: 3, name: '催眠')],
    );

    expect(query.matchesWork(matchWork), isTrue);
    expect(query.matchesWork(missingKeyword), isFalse);
    expect(query.matchesWork(missingTag), isFalse);
    expect(query.matchesWork(hitExcludedTag), isFalse);
  });

  test('pure tag exclusion query has no positive criteria and filters out excluded tags', () {
    final query = ParsedSearchQuery.parse('\$-tag:催眠\$');
    expect(query.hasPositiveCriteria, isFalse);
    expect(query.hasExclusions, isTrue);
    expect(query.excludedTags, ['催眠']);

    final clean = _work(
      id: 2001,
      title: 'ASMR',
      tags: const [Tag(id: 1, name: '耳かき')],
    );
    final excluded = _work(
      id: 2002,
      title: 'ASMR',
      tags: const [Tag(id: 3, name: '催眠')],
    );
    expect(query.passesExclusions(clean), isTrue);
    expect(query.passesExclusions(excluded), isFalse);
  });

  test('keyword matching searches title, circle, VA, RJ ID, and localized tag aliases', () {
    final work = _work(
      id: 123456,
      title: '星夜のささやき',
      circle: '月光社团',
      vas: const [Va(id: 'v1', name: '花澤香菜')],
      tags: const [Tag(id: 1, name: '耳かき')],
    );
    expect(TagSearchMatcher.workMatchesKeywords(work, ['星夜']), isTrue);
    expect(TagSearchMatcher.workMatchesKeywords(work, ['月光']), isTrue);
    expect(TagSearchMatcher.workMatchesKeywords(work, ['花澤']), isTrue);
    expect(TagSearchMatcher.workMatchesKeywords(work, ['RJ123456']), isTrue);
    expect(TagSearchMatcher.workMatchesKeywords(work, ['掏耳']), isTrue);
    expect(TagSearchMatcher.workMatchesKeywords(work, ['星夜 掏耳']), isTrue);
    expect(TagSearchMatcher.workMatchesKeywords(work, ['星夜 不存在']), isFalse);
  });
}
