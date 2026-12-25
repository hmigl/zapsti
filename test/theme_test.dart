import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stickers/src/theme/app_theme.dart';
import 'package:stickers/src/theme/palette.dart';

double contrast(Color a, Color b) {
  final (la, lb) = (a.computeLuminance(), b.computeLuminance());
  return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05);
}

void main() {
  for (final (name, p) in [('light', Palette.light), ('dark', Palette.dark)]) {
    test('$name palette keeps text readable', () {
      final pairs = {
        'text on background': (p.text, p.background),
        'text on surface': (p.text, p.surface),
        'soft text on background': (p.textSoft, p.background),
        'soft text on surface': (p.textSoft, p.surface),
        'main button': (p.onAccent, p.accent),
        'active on background': (p.active, p.background),
        'active on surface': (p.active, p.surface),
        'on active': (p.onActive, p.active),
        'danger on background': (p.danger, p.background),
        'danger on surface': (p.danger, p.surface),
        'on danger': (p.onDanger, p.danger),
      };
      pairs.forEach((pair, colors) => expect(contrast(colors.$1, colors.$2), greaterThanOrEqualTo(4.5), reason: pair));
    });
  }

  for (final brightness in Brightness.values) {
    test('a color picked by the user stays readable and leaves the main button alone (${brightness.name})', () {
      final normal = buildTheme(brightness);
      for (final picked in [...Colors.primaries, Colors.black, Colors.white, Colors.grey]) {
        final theme = buildTheme(brightness, activeColor: picked);
        final colors = theme.extension<AppColors>()!;
        expect(contrast(colors.active, theme.colorScheme.surface), greaterThanOrEqualTo(4.5), reason: '$picked');
        expect(contrast(colors.onActive, colors.active), greaterThanOrEqualTo(4.5), reason: '$picked');
        expect(theme.colorScheme.primary, normal.colorScheme.primary);
      }
    });
  }

  testWidgets('only the main button is filled with the accent', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Column(
          children: [
            FilledButton(onPressed: () {}, child: const Text('main')),
            FilledButton.tonal(onPressed: () {}, child: const Text('tonal')),
            ElevatedButton(onPressed: () {}, child: const Text('elevated')),
          ],
        ),
      ),
    );
    Color? fill(String label) =>
        tester.widget<Material>(find.ancestor(of: find.text(label), matching: find.byType(Material)).first).color;
    expect(fill('main'), Palette.light.accent);
    expect(fill('tonal'), Palette.light.surface);
    expect(fill('elevated'), Palette.light.surface);
  });
}
