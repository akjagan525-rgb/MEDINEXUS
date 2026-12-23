import 'dart:io';

/// Lightweight local HTTP server for opening the compiled MicroGlu Web app
/// (`build/web`) directly in Chrome or Edge on a laptop.
Future<void> main(List<String> args) async {
  final rootDir = Directory(
    args.isNotEmpty ? args.first : 'build/web',
  ).absolute;
  final port = args.length > 1 ? int.tryParse(args[1]) ?? 8080 : 8080;

  if (!rootDir.existsSync()) {
    stderr.writeln('Error: ${rootDir.path} not found. Run `flutter build web` first.');
    exit(1);
  }

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  stdout.writeln('MicroGlu Web running at http://127.0.0.1:${server.port}/');

  await for (final request in server) {
    final rawPath = request.uri.path == '/' ? '/index.html' : request.uri.path;
    if (rawPath == '/flutter_service_worker.js') {
      // Self-destructing Service Worker: guarantees any browser tab with a
      // previously cached 2s-era SW clears CacheStorage, unregisters, and
      // reloads the current JS bundle immediately.
      const cleanupSw = '''
self.addEventListener('install', function() { self.skipWaiting(); });
self.addEventListener('activate', function(event) {
  event.waitUntil(
    caches.keys().then(function(keys) {
      return Promise.all(keys.map(function(k) { return caches.delete(k); }));
    }).then(function() {
      return self.registration.unregister();
    }).then(function() {
      return self.clients.matchAll();
    }).then(function(clients) {
      clients.forEach(function(client) { client.navigate(client.url); });
    })
  );
});
''';
      request.response.headers.contentType =
          ContentType('application', 'javascript', charset: 'utf-8');
      request.response.headers.set(
        'Cache-Control',
        'no-store, no-cache, must-revalidate, max-age=0',
      );
      request.response.headers.set('Pragma', 'no-cache');
      request.response.headers.set('Expires', '0');
      request.response.write(cleanupSw);
      await request.response.close();
      continue;
    }

    final relativePath = rawPath.startsWith('/') ? rawPath.substring(1) : rawPath;
    final requested = File('${rootDir.path}${Platform.pathSeparator}${relativePath.replaceAll('/', Platform.pathSeparator)}');

    final file = requested.existsSync()
        ? requested
        : File('${rootDir.path}${Platform.pathSeparator}index.html');

    request.response.headers.contentType = _contentTypeFor(file.path);
    request.response.headers.set(
      'Cache-Control',
      'no-store, no-cache, must-revalidate, max-age=0',
    );
    request.response.headers.set('Pragma', 'no-cache');
    request.response.headers.set('Expires', '0');
    await request.response.addStream(file.openRead());
    await request.response.close();
  }
}

ContentType _contentTypeFor(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.html')) return ContentType.html;
  if (lower.endsWith('.js')) return ContentType('application', 'javascript', charset: 'utf-8');
  if (lower.endsWith('.mjs')) return ContentType('application', 'javascript', charset: 'utf-8');
  if (lower.endsWith('.css')) return ContentType('text', 'css', charset: 'utf-8');
  if (lower.endsWith('.json')) return ContentType.json;
  if (lower.endsWith('.png')) return ContentType('image', 'png');
  if (lower.endsWith('.svg')) return ContentType('image', 'svg+xml');
  if (lower.endsWith('.wasm')) return ContentType('application', 'wasm');
  if (lower.endsWith('.otf')) return ContentType('font', 'otf');
  if (lower.endsWith('.ttf')) return ContentType('font', 'ttf');
  if (lower.endsWith('.woff2')) return ContentType('font', 'woff2');
  return ContentType.binary;
}
