import 'package:material_ui/material_ui.dart';

import '../layout/breakpoints.dart';
import '../theme/tokens.dart';

/// Title row + body used by non-calendar sections.
class PageScaffold extends StatelessWidget {
  const PageScaffold({required this.title, required this.body, super.key});

  final String title;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final compact =
        LayoutSize.of(MediaQuery.sizeOf(context).width) == LayoutSize.compact;
    final horizontal = compact ? WTokens.mobilePadding : WTokens.contentPadding;
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              horizontal,
              compact ? WTokens.space4 : WTokens.space5,
              horizontal,
              WTokens.space3,
            ),
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: compact
                    ? Theme.of(context).textTheme.titleLarge
                    : Theme.of(context).textTheme.headlineSmall,
              ),
            ),
          ),
          const Divider(),
          Expanded(child: body),
        ],
      ),
    );
  }
}
