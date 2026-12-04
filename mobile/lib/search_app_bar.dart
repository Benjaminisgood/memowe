// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Supplies the signed-in navigator's search action to any page.
class AppSearchScope extends InheritedWidget {
  const AppSearchScope({
    super.key,
    required this.onSearch,
    required super.child,
  });

  final ValueChanged<BuildContext> onSearch;

  static AppSearchScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppSearchScope>();

  @override
  bool updateShouldNotify(AppSearchScope oldWidget) =>
      onSearch != oldWidget.onSearch;
}

class AppSearchButton extends StatelessWidget {
  const AppSearchButton({super.key});

  @override
  Widget build(BuildContext context) {
    final search = AppSearchScope.maybeOf(context);
    if (search == null) return const SizedBox.shrink();
    return IconButton(
      key: const ValueKey('chat-search-entry'),
      tooltip: '搜索',
      icon: const Icon(Icons.search),
      onPressed: () => search.onSearch(context),
    );
  }
}

class SearchAppBar extends AppBar {
  SearchAppBar({
    super.key,
    super.title,
    super.leading,
    super.centerTitle,
    List<Widget> actions = const [],
  }) : super(actions: [...actions, const AppSearchButton()]);
}
