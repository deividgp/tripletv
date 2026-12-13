import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// A one-off page on the local network to hand text to the TV from a phone
/// or a PC (a TV has no file picker and typing a WireGuard key with the
/// remote is not an option).
///
/// Serves `http://<ip>:<port>/<code>/` with a form (paste or pick a file);
/// the first submission completes [received] and the server closes. The
/// random code in the path keeps other devices on the network from stumbling
/// on it; it lives only while the screen that opened it is showing.
class LanReceive {
  final String title;
  final String hint;
  final HttpServer _server;
  final String code;
  final _done = Completer<({String name, String text})>();

  LanReceive._(this._server, this.code, this.title, this.hint) {
    _server.listen(_handle, onError: (_) {});
  }

  static Future<LanReceive> start({required String title, required String hint}) async {
    final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    const chars = 'abcdefghjkmnpqrstuvwxyz23456789';
    final rnd = Random.secure();
    final code = List.generate(6, (_) => chars[rnd.nextInt(chars.length)]).join();
    return LanReceive._(server, code, title, hint);
  }

  int get port => _server.port;
  Future<({String name, String text})> get received => _done.future;

  /// Addresses this device has on the local network (Wi-Fi/Ethernet).
  static Future<List<String>> localAddresses() async {
    final out = <String>[];
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        if (!a.isLoopback && !a.isLinkLocal) out.add(a.address);
      }
    }
    // Typical home networks first.
    out.sort((a, b) => (a.startsWith('192.168.') ? 0 : 1).compareTo(b.startsWith('192.168.') ? 0 : 1));
    return out;
  }

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    final path = req.uri.path;
    if (!path.startsWith('/$code')) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }
    if (req.method == 'POST' && !_done.isCompleted) {
      final body = await utf8.decodeStream(req).timeout(const Duration(seconds: 20), onTimeout: () => '');
      final form = Uri.splitQueryString(body);
      final text = (form['text'] ?? '').trim();
      if (text.isEmpty) {
        _page(res, error: 'No llegó nada: pega el texto o elige un archivo.');
      } else {
        // Answer the browser first: completing closes the server.
        _page(res, sent: true);
        await res.close();
        _done.complete((name: (form['name'] ?? '').trim(), text: text));
        return;
      }
      await res.close();
      return;
    }
    _page(res);
    await res.close();
  }

  void _page(HttpResponse res, {bool sent = false, String? error}) {
    res.headers.contentType = ContentType.html;
    String esc(String s) => const HtmlEscape().convert(s);
    res.write('''<!doctype html><html lang="es"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>TripleTV · ${esc(title)}</title>
<style>
body{font-family:system-ui,sans-serif;background:#0d0f14;color:#e8eaf0;margin:0;padding:24px;max-width:640px}
h1{font-size:22px;margin:0 0 8px}p{color:#b4b9c6;line-height:1.45}
textarea,input[type=text]{width:100%;box-sizing:border-box;background:#171a22;color:#e8eaf0;border:1px solid #2c3140;border-radius:10px;padding:12px;font:14px ui-monospace,monospace}
textarea{height:220px}label{display:block;margin:16px 0 6px;color:#b4b9c6}
button{margin-top:16px;background:#5fd4ee;color:#061015;border:0;border-radius:24px;padding:12px 24px;font-size:16px;font-weight:600}
.ok{color:#7ee2a8;font-size:18px}.err{color:#ff8a80}
</style></head><body>
<h1>TripleTV · ${esc(title)}</h1>
${sent ? '<p class="ok">Enviado. Ya puedes mirar la tele.</p>' : '''
<p>${esc(hint)}</p>${error != null ? '<p class="err">${esc(error)}</p>' : ''}
<form method="post">
<label>Archivo</label><input type="file" id="f" accept=".conf,text/plain">
<label>o pega el contenido</label><textarea name="text" id="t" placeholder="[Interface]&#10;PrivateKey = …"></textarea>
<label>Nombre (opcional)</label><input type="text" name="name" id="n">
<button type="submit">Enviar a la tele</button>
</form>
<script>
document.getElementById('f').onchange=e=>{const file=e.target.files[0];if(!file)return;
const r=new FileReader();r.onload=()=>{document.getElementById('t').value=r.result;
const n=document.getElementById('n');if(!n.value)n.value=file.name.replace(/\\.conf\$/i,'')};r.readAsText(file)};
</script>'''}
</body></html>''');
  }
}
