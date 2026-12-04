part of '../../app.dart';

const _includeChildVisit =
    String.fromEnvironment('MEMOWE_CHILD_VISIT_PLUGIN', defaultValue: '1') ==
    '1';

ChildVisitRequest _childVisitRequest(MemoweStore store) {
  final request = store.bindChatPlugin('child-visit');
  return (method, action, body) async {
    try {
      return await request(method, action, body);
    } on ApiFailure catch (error) {
      if (error.status != 404 || method != 'GET') rethrow;
      await store.setChatPluginListening(ChatPlugin.childVisit, false);
      throw const ApiFailure(404, '这台服务器未启用「小孩来访」插件');
    }
  };
}

ValueChanged<bool> _childVisitPreference(
  BuildContext context,
  MemoweStore store,
) =>
    (enabled) => _action(
      context,
      () => store.setChatPluginListening(ChatPlugin.childVisit, enabled),
    );

Widget _childVisitSlot(BuildContext context, MemoweStore store) =>
    ChildVisitSlot(
      request: _childVisitRequest(store),
      onOpen: () => _openChildVisit(context),
      onEnabledChanged: _childVisitPreference(context, store),
    );

Future<void> _openChildVisit(BuildContext context) async {
  final store = _World.of(context);
  await _push<void>(
    context,
    ChildVisitPage(
      request: _childVisitRequest(store),
      onEnabledChanged: _childVisitPreference(context, store),
    ),
  );
}
