import 'package:armoury_flutter/core/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('uses the bundled monospace family across both themes', () {
    expect(AppTypography.mono().fontFamily, 'JetBrainsMono');
    expect(AppTypography.title().fontWeight, FontWeight.bold);
    for (final isLight in [false, true]) {
      final theme = buildTerminalTheme(isLight: isLight);
      expect(theme.textTheme.bodyMedium?.fontFamily, 'JetBrainsMono');
    }
  });

  test('packages all typefaces and the matching license', () async {
    for (final weight in ['Regular', 'Bold', 'ExtraBold']) {
      final bytes = await rootBundle.load(
        'assets/fonts/JetBrainsMono-$weight.ttf',
      );
      expect(bytes.getUint32(0), 0x00010000);
    }
    final license = await rootBundle.loadString(
      'assets/fonts/LICENSE-JetBrainsMono.txt',
    );
    expect(license, contains('SIL OPEN FONT LICENSE'));
  });
}
