import 'package:flutter_test/flutter_test.dart';
import 'package:vaelik/terminal/links.dart';

void main() {
  test('a link whose text names another site misleads', () {
    expect(linkMisleads('bank.example.com', 'https://evil.test/x'), isTrue);
    expect(
      linkMisleads('https://bank.example.com/login', 'https://evil.test'),
      isTrue,
    );
    expect(
      linkMisleads('Bank.Example.com', 'https://bank.example.com/x'),
      isFalse,
    );
    // Words, or the URL itself, say nothing about where it goes.
    expect(linkMisleads('the docs', 'https://vaelik.dev'), isFalse);
    expect(linkMisleads('docs', 'https://vaelik.dev'), isFalse);
    expect(
      linkMisleads('https://vaelik.dev', 'https://vaelik.dev'),
      isFalse,
    );
  });
}
