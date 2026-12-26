import 'package:archipelago/feed.dart';
import 'package:flutter_test/flutter_test.dart';

CommentData _comment({
  required String id,
  required String name,
  String parent = '',
  String root = '',
  String target = '',
}) {
  return CommentData.fromJson({
    'id': id,
    'text': 'text',
    'like_count': 0,
    'reply_count': 0,
    'ctime': 0,
    'user_name': name,
    'user_avatar': '',
    'parent': parent,
    'root': root,
    'reply_to_name': target,
  });
}

void main() {
  final root = _comment(id: 'root', name: 'root-user', root: 'root');

  test('direct replies to the root do not show a target', () {
    final reply = _comment(id: 'r1', name: 'A', parent: 'root', root: 'root');
    expect(commentReplyTargetName(root, reply, [reply]), '');
  });

  test('Douyin nested replies use reply_to_username', () {
    final reply = _comment(
      id: 'r2',
      name: 'B',
      parent: 'r1',
      root: 'root',
      target: 'A',
    );
    expect(commentReplyTargetName(root, reply, [reply]), 'A');
  });

  test('Bilibili nested replies resolve the parent from loaded replies', () {
    final parent = _comment(id: 'r1', name: 'A', parent: 'root', root: 'root');
    final reply = _comment(id: 'r2', name: 'B', parent: 'r1', root: 'root');
    expect(commentReplyTargetName(root, reply, [parent, reply]), 'A');
  });

  test('nested replies with an unloaded parent omit the target', () {
    final reply = _comment(
      id: 'r2',
      name: 'B',
      parent: 'missing',
      root: 'root',
    );
    expect(commentReplyTargetName(root, reply, [reply]), '');
  });

  test('CommentData parses parent, root and reply target fields', () {
    final comment = _comment(
      id: 'r2',
      name: 'B',
      parent: 'r1',
      root: 'root',
      target: 'A',
    );
    expect(comment.parentId, 'r1');
    expect(comment.rootId, 'root');
    expect(comment.replyToName, 'A');
  });
}
