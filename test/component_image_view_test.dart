import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:armoury_flutter/core/sync/backend_api.dart';
import 'package:armoury_flutter/providers/app_providers.dart';
import 'package:armoury_flutter/providers/viewmodels/auth_viewmodel.dart';
import 'package:armoury_flutter/widgets/component_image_view.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// Test the pinned cache without using the machine's real cache directories.
// ignore: depend_on_referenced_packages
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

Widget _preview(String? image) => ProviderScope(
  child: MaterialApp(
    home: Center(
      child: ComponentImageView(imageSource: image, width: 180, height: 180),
    ),
  ),
);

void main() {
  testWidgets('missing photo link is distinguished from an unavailable photo', (
    tester,
  ) async {
    for (final ref in <String?>[null, '', 'none']) {
      await tester.pumpWidget(_preview(ref));
      expect(find.text('[NO MEDIA LINKED]'), findsOneWidget);
      expect(find.text('[PHOTO UNAVAILABLE]'), findsNothing);
    }
  });

  testWidgets('linked local photo that cannot be found reports unavailable', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('armoury-photo-view-');
    addTearDown(() => temp.deleteSync(recursive: true));
    await tester.pumpWidget(
      _preview(File.fromUri(temp.uri.resolve('missing-photo.jpg')).path),
    );
    expect(find.text('[PHOTO UNAVAILABLE]'), findsOneWidget);
    expect(find.text('[NO MEDIA LINKED]'), findsNothing);
  });

  testWidgets('private photo is fetched only for matching active account', (
    tester,
  ) async {
    final api = _PrivatePhotoTestApi();
    final auth = _PrivatePhotoAuth();
    final scope = ProviderContainer(
      overrides: [
        backendApiProvider.overrideWithValue(api),
        authViewModelProvider.overrideWith(() => auth),
      ],
    );
    addTearDown(scope.dispose);
    await tester.pumpWidget(_privatePreview(scope));
    expect(find.text('[PHOTO UNAVAILABLE]'), findsOneWidget);
    expect(api.requests, isEmpty);

    auth.useAccount('account-a');
    await tester.pump();
    expect(find.text('[PHOTO UNAVAILABLE]'), findsOneWidget);
    expect(api.requests, isEmpty);

    api.account = 'account-b';
    auth.useAccount('account-b');
    await tester.pump();
    expect(api.requests, ['account-b']);
    expect(find.byType(CachedNetworkImage), findsNothing);
    api.responses.single.complete(
      File('assets/res/icon.png').readAsBytesSync(),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);

    api.account = null;
    auth.useAccount(null);
    await tester.pump();
    expect(find.byType(Image), findsNothing);
    expect(find.text('[PHOTO UNAVAILABLE]'), findsOneWidget);
  });

  testWidgets('late private photo response cannot cross an account switch', (
    tester,
  ) async {
    final api = _PrivatePhotoTestApi()..account = 'account-a';
    final auth = _PrivatePhotoAuth(initialAccount: 'account-a');
    final scope = ProviderContainer(
      overrides: [
        backendApiProvider.overrideWithValue(api),
        authViewModelProvider.overrideWith(() => auth),
      ],
    );
    addTearDown(scope.dispose);
    await tester.pumpWidget(_privatePreview(scope));
    expect(api.requests, ['account-a']);

    api.account = 'account-b';
    auth.useAccount('account-b');
    await tester.pump();
    expect(api.requests, ['account-a', 'account-b']);
    api.responses[0].complete(File('assets/res/icon.png').readAsBytesSync());
    await tester.pump();
    expect(find.byType(Image), findsNothing);
    api.responses[1].completeError(StateError('server denied photo'));
    await tester.pump();
    expect(find.text('[PHOTO UNAVAILABLE]'), findsOneWidget);
    expect(find.byType(CachedNetworkImage), findsNothing);
  });

  testWidgets('a delayed private photo does not cross a same-account reentry', (
    tester,
  ) async {
    final api = _PrivatePhotoTestApi()..account = 'account-a';
    final auth = _PrivatePhotoAuth(initialAccount: 'account-a');
    final scope = ProviderContainer(
      overrides: [
        backendApiProvider.overrideWithValue(api),
        authViewModelProvider.overrideWith(() => auth),
      ],
    );
    addTearDown(scope.dispose);
    await tester.pumpWidget(_privatePreview(scope));
    expect(api.requests, ['account-a']);
    // Changes inside the same active session do not restart image requests.
    auth.useAccount('account-a', role: 'admin');
    await tester.pump();
    expect(api.requests, ['account-a']);

    api.account = null;
    auth.useAccount(null);
    api.account = 'account-a';
    auth.useAccount('account-a');
    await tester.pump();
    expect(api.requests, ['account-a', 'account-a']);

    api.responses[0].complete(File('assets/res/icon.png').readAsBytesSync());
    await tester.pump();
    expect(find.byType(Image), findsNothing);
    api.responses[1].completeError(StateError('server denied fresh request'));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(find.text('[PHOTO UNAVAILABLE]'), findsOneWidget);
  });

  testWidgets('a legacy private cache file cannot replace denied media', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('armoury-legacy-cache-');
    final platform = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FixturePhotoPaths(temp.path);
    const privateUrl =
        'https://example.invalid/functions/v1/armoury-media?path=synthetic.png';
    const publicUrl = 'https://example.invalid/images/public.png';
    final bytes = File('assets/res/icon.png').readAsBytesSync();
    final publicBytes = Uint8List.fromList([...bytes, 1]);
    final draftBytes = Uint8List.fromList([...bytes, 2]);
    final draft = File.fromUri(temp.uri.resolve('unsent-draft.png'))
      ..writeAsBytesSync(draftBytes);
    final api = _PrivatePhotoTestApi()..account = 'account-b';
    final scope = ProviderContainer(
      overrides: [
        backendApiProvider.overrideWithValue(api),
        authViewModelProvider.overrideWith(
          () => _PrivatePhotoAuth(initialAccount: 'account-b'),
        ),
      ],
    );
    addTearDown(scope.dispose);
    DefaultCacheManager? cache;
    late String oldPrivateFile;
    late String publicFile;
    try {
      await tester.runAsync(() async {
        final fixtureCache = DefaultCacheManager();
        cache = fixtureCache;
        oldPrivateFile = (await fixtureCache.putFile(privateUrl, bytes)).path;
        publicFile = (await fixtureCache.putFile(publicUrl, publicBytes)).path;
        expect(
          (await fixtureCache.getFileFromCache(privateUrl))?.file.path,
          oldPrivateFile,
        );
      });
      await tester.pumpWidget(_privatePreview(scope));
      expect(api.requests, ['account-b']);
      api.responses.single.completeError(StateError('server denied photo'));
      await tester.pumpAndSettle();
      expect(find.text('[PHOTO UNAVAILABLE]'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(find.byType(CachedNetworkImage), findsNothing);

      // Ignoring historical cache entries is distinct from purging them.
      // Neither the old cache nor unrelated offline work is deleted here.
      expect(File(oldPrivateFile).readAsBytesSync(), bytes);
      expect(File(publicFile).readAsBytesSync(), publicBytes);
      expect(draft.readAsBytesSync(), draftBytes);
    } finally {
      await tester.runAsync(() async {
        try {
          await cache?.dispose();
        } finally {
          PathProviderPlatform.instance = platform;
          temp.deleteSync(recursive: true);
        }
      });
    }
  });

  testWidgets('a direct private endpoint does not use the public cache', (
    tester,
  ) async {
    await tester.pumpWidget(
      _preview(
        'https://example.invalid/functions/v1/armoury-media?path=fixture',
      ),
    );
    expect(find.text('[PHOTO UNAVAILABLE]'), findsOneWidget);
    expect(find.byType(CachedNetworkImage), findsNothing);
  });
}

Widget _privatePreview(ProviderContainer scope) => UncontrolledProviderScope(
  container: scope,
  child: const MaterialApp(
    home: Center(
      child: ComponentImageView(
        imageSource: 'storage://component-images/synthetic.png',
        width: 180,
        height: 180,
      ),
    ),
  ),
);

class _PrivatePhotoTestApi extends BackendApi {
  String? account;
  final requests = <String>[];
  final responses = <Completer<List<int>>>[];

  @override
  String? get authenticatedAccountKey => account;

  @override
  bool get isAuthenticated => account != null;

  @override
  Future<List<int>> downloadImage(Uri uri) {
    requests.add(account!);
    final response = Completer<List<int>>();
    responses.add(response);
    return response.future;
  }
}

class _PrivatePhotoAuth extends AuthViewModel {
  _PrivatePhotoAuth({this.initialAccount});

  final String? initialAccount;

  static AuthState _state(String? key, {String role = 'viewer'}) => key == null
      ? const AuthState()
      : AuthState(
          email: '$key@example.invalid',
          accountKey: key,
          status: 'active',
          role: role,
        );

  @override
  AuthState build() => _state(initialAccount);

  void useAccount(String? key, {String role = 'viewer'}) =>
      state = _state(key, role: role);
}

class _FixturePhotoPaths extends PathProviderPlatform {
  _FixturePhotoPaths(this.path);

  final String path;

  @override
  Future<String?> getTemporaryPath() async => path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}
