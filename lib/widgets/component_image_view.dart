import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme.dart';
import '../providers/app_providers.dart';

import '../providers/viewmodels/auth_viewmodel.dart';

typedef _PhotoSession = (String, Object);

final _activePhotoAccount = authViewModelProvider.select(
  (auth) => auth.isAuthenticated ? auth.accountKey : null,
);

// Listen to the auth transition, not just the account at the next paint.
// Sign-out and reentry can happen before the UI rebuilds, with the same ID.
final _photoSessionProvider =
    NotifierProvider<_PhotoSessionNotifier, _PhotoSession?>(
      _PhotoSessionNotifier.new,
    );

class _PhotoSessionNotifier extends Notifier<_PhotoSession?> {
  @override
  _PhotoSession? build() {
    ref.listen(_activePhotoAccount, (_, account) {
      state = _newSession(account);
    });
    return _newSession(ref.read(_activePhotoAccount));
  }

  _PhotoSession? _newSession(String? account) =>
      account == null ? null : (account, Object());
}

// Keep authenticated image bytes out of the URL-only disk cache, and never
// show a response from an earlier app session.
final _privatePhotoProvider = FutureProvider.autoDispose
    .family<Uint8List, (_PhotoSession, String)>((ref, request) async {
      final (session, source) = request;
      final account = session.$1;
      final api = ref.watch(backendApiProvider);
      var disposed = false;
      ref.onDispose(() => disposed = true);

      bool sessionMatches() =>
          !disposed &&
          ref.read(_photoSessionProvider) == session &&
          api.isAuthenticated &&
          api.authenticatedAccountKey == account;

      if (!sessionMatches()) {
        throw StateError('No matching private media session.');
      }
      final bytes = await api.downloadImage(Uri.parse(source));
      if (!sessionMatches()) {
        throw StateError('Private media session changed.');
      }
      if (bytes.isEmpty) throw StateError('Private media response was empty.');
      return Uint8List.fromList(bytes);
    });

class ComponentImageView extends ConsumerWidget {
  final String? imageSource;
  final double? height;
  final double? width;
  final BoxFit fit;

  const ComponentImageView({
    super.key,
    required this.imageSource,
    this.height,
    this.width,
    this.fit = BoxFit.cover,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final src = imageSource?.trim();

    if (src == null || src.isEmpty || src == 'none') {
      return _buildPlaceholder();
    }

    // 1. Check if it's an asset or starts with /res/
    if (src.startsWith('assets/')) {
      return Image.asset(
        src,
        height: height ?? double.infinity,
        width: width ?? double.infinity,
        fit: fit,
        errorBuilder: (_, _, _) => _buildPlaceholder(linked: true),
      );
    }

    if (src.startsWith('/res/')) {
      final assetPath = 'assets$src';
      return Image.asset(
        assetPath,
        height: height ?? double.infinity,
        width: width ?? double.infinity,
        fit: fit,
        errorBuilder: (_, _, _) => _buildPlaceholder(linked: true),
      );
    }

    if (src.startsWith('storage://')) {
      final session = ref.watch(_photoSessionProvider);
      if (session == null) return _buildPlaceholder(linked: true);
      final account = session.$1;
      final api = ref.watch(backendApiProvider);
      if (!api.isAuthenticated || api.authenticatedAccountKey != account) {
        return _buildPlaceholder(linked: true);
      }
      return ref
          .watch(_privatePhotoProvider((session, src)))
          .when(
            data: (bytes) => Image.memory(
              bytes,
              key: ValueKey((session, src)),
              height: height ?? double.infinity,
              width: width ?? double.infinity,
              fit: fit,
              errorBuilder: (_, _, _) => _buildPlaceholder(linked: true),
            ),
            loading: _buildLoading,
            error: (_, _) => _buildPlaceholder(linked: true),
          );
    }

    // 2. Check if it's a web/http URL
    if (src.startsWith('http://') || src.startsWith('https://')) {
      if (Uri.tryParse(src)?.path == '/functions/v1/armoury-media') {
        return _buildPlaceholder(linked: true);
      }
      return _networkImage(src);
    }

    // 3. Local file path (saved from camera/gallery)
    final file = File(src);
    if (file.existsSync()) {
      final pixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
      final int? cacheW = (width != null && width!.isFinite && width! > 0)
          ? (width! * pixelRatio).round()
          : null;
      final int? cacheH = (height != null && height!.isFinite && height! > 0)
          ? (height! * pixelRatio).round()
          : null;

      return Image.file(
        file,
        height: height ?? double.infinity,
        width: width ?? double.infinity,
        cacheWidth: cacheW,
        cacheHeight: cacheH,
        fit: fit,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _buildPlaceholder(linked: true),
      );
    }

    // Fallback if path doesn't exist on disk
    return _buildPlaceholder(linked: true);
  }

  Widget _networkImage(String url) => CachedNetworkImage(
    imageUrl: url,
    height: height ?? double.infinity,
    width: width ?? double.infinity,
    fit: fit,
    placeholder: (_, _) => _buildLoading(),
    errorWidget: (_, _, _) => _buildPlaceholder(linked: true),
  );

  Widget _buildLoading() {
    return Container(
      height: height ?? double.infinity,
      width: width ?? double.infinity,
      color: AppColors.cardBgHighlight,
    );
  }

  Widget _buildPlaceholder({bool linked = false}) {
    return Container(
      height: height ?? double.infinity,
      width: width ?? double.infinity,
      color: AppColors.cardBgElevated,
      child: Center(
        child: Text(
          linked ? '[PHOTO UNAVAILABLE]' : '[NO MEDIA LINKED]',
          style: AppTypography.caption(color: AppColors.dimmer),
        ),
      ),
    );
  }
}
