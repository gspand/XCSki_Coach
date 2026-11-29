import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The one way the app opens a bottom sheet. However long the content,
/// the sheet always leaves the status bar and a strip of the page free
/// (tap there to close), shows a close button, scrolls its content and
/// closes on a swipe down, also when the swipe starts on scrolled content
/// at its top.
Future<T?> showXcSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxWidth = 900,
  Color? backgroundColor,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: backgroundColor,
  constraints: BoxConstraints(maxWidth: maxWidth),
  builder: (context) => XcSheetFrame(child: builder(context)),
);

/// Height of the free strip above an open sheet, as a share of the space
/// below the status bar.
const xcSheetFreeShare = .1;

class XcSheetFrame extends StatefulWidget {
  const XcSheetFrame({super.key, required this.child});
  final Widget child;

  @override
  State<XcSheetFrame> createState() => _XcSheetFrameState();
}

class _XcSheetFrameState extends State<XcSheetFrame> {
  var _closing = false;

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).maybePop();
  }

  /// A downward pull past the top of the content closes the sheet, as it
  /// does on the handle. iOS reports the pull as negative scroll offset,
  /// Android as overscroll.
  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical || n.depth != 0) return false;
    final dragging = switch (n) {
      ScrollUpdateNotification(:final dragDetails) => dragDetails != null,
      OverscrollNotification(:final dragDetails) => dragDetails != null,
      _ => false,
    };
    if (!dragging) return false;
    final pulled = n is OverscrollNotification
        ? n.overscroll < -8
        : n.metrics.pixels < n.metrics.minScrollExtent - 70;
    if (pulled) _close();
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return LayoutBuilder(
      builder: (context, box) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: box.maxHeight.isFinite
              ? box.maxHeight * (1 - xcSheetFreeShare)
              : MediaQuery.sizeOf(context).height * .85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Handle and close button stay outside the scrolling content, so
            // a drag here always moves the sheet.
            SizedBox(
              height: 44,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: muted.withValues(alpha: .45),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Positioned(
                    right: 4,
                    top: 0,
                    bottom: 0,
                    child: IconButton(
                      key: const ValueKey('sheet-close'),
                      tooltip: 'Schließen',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        _close();
                      },
                    ),
                  ),
                ],
              ),
            ),
            Flexible(
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: widget.child,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
