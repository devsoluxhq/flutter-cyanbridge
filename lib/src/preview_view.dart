// SPDX-License-Identifier: Apache-2.0
import 'package:flutter/widgets.dart';

import '../flutter_cyanbridge.dart';

/// Displays a native decoded preview without copying frames through Dart.
/// The host controls size/aspect ratio and must close the session when finished.
final class CyanBridgePreview extends StatelessWidget {
  /// Create a view for an already connected preview session.
  const CyanBridgePreview({required this.session, super.key});

  /// The owning native session.
  final PreviewSession session;
  @override
  Widget build(BuildContext context) => Texture(textureId: session.textureId);
}
