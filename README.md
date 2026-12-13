# TripleTV

Reproductor de listas **Xtream Codes** (IPTV) para **Windows**, **Linux** y **Android TV**, hecho con Flutter y
[media_kit](https://github.com/media-kit/media-kit) (libmpv).

TripleTV es solo un reproductor: no incluye ninguna lista, canal ni contenido. Necesitas tu propia
suscripción a un proveedor Xtream Codes.

## Instalación

Descarga la última versión en [Releases](https://github.com/tonijota/tripletv/releases/latest).
La app avisa sola cuando hay una versión nueva y se actualiza desde **Ajustes → TripleTV (versión)**.

### Android TV (NVIDIA Shield, Chromecast con Google TV, Fire TV…)

1. Descarga `tripletv-X.Y.Z-android-arm64.apk`. Es el que sirve para casi todas las teles; usa
   `armv7` solo en aparatos antiguos de 32 bits.
2. En la tele, instala la app **Downloader** (AFTVnews) y escribe la URL del APK. También puedes
   usar `adb install` o copiarlo con una memoria USB.
3. Permite «instalar aplicaciones desconocidas» a la app que uses para abrirlo.

### Windows 10/11 (64 bits)

Descarga `tripletv-X.Y.Z-windows-x64.zip`, descomprímelo en una carpeta tuya (por ejemplo en
`Documentos`, no en `Archivos de programa`, para que se pueda actualizar sola) y abre `tripletv.exe`.

### Linux (64 bits)

Descarga `tripletv-X.Y.Z-linux-x86_64.AppImage`, guárdalo en una carpeta tuya (por ejemplo
`~/Aplicaciones`), márcalo como ejecutable (*Propiedades → Permisos → Permitir ejecutar*, o
`chmod +x`) y ábrelo. Lleva dentro libmpv y ffmpeg: no hay que instalar nada.

Funciona en Ubuntu 22.04 o posterior y derivadas (Linux Mint 21 y 22, Pop!_OS, Zorin…),
Debian 12, Fedora, Arch y otras distribuciones de esa época o más nuevas. Se actualiza sola
reemplazando el archivo.

## Funciones

- Varias listas Xtream (servidor, usuario, contraseña) con reconexión automática a la última.
- **Inicio «Para ti»**: seguir viendo, canales favoritos y «Mis números», ver luego, mejor valoradas en IMDb y novedades.
- **Guía de programación** (EPG de Xtream): ahora/después en los canales y el reproductor, y guía en rejilla.
- **Mis números**: asigna canales a números y ve directo a ellos tecleando el número; canal anterior.
- Directo, Películas y Series con categorías, filtro de texto, fichas y temporadas/episodios.
- **Categorías fijadas** arriba del todo, en el orden en que las fijes.
- Portadas con **nota de IMDb** y año. Se puede ordenar por nota IMDb, por fecha de inclusión en la lista, por año de estreno o por nombre, y **filtrar por nota mínima**.
- **Menú con pulsación larga** (mantener OK o clic derecho): ver, favoritos, asignar número, ocultar la categoría, quitar del historial, marcar episodios como vistos hasta ese.
- **Buscador** global o por catálogo (Directo, Películas, Series), sin distinguir acentos.
- **Historial** con progreso: reanudar donde lo dejaste, marcas de visto/en curso en portadas y episodios, quitar elementos o vaciarlo.
- **Mi lista**: *Ver luego* (las películas se quitan solas al terminarlas) y *Favoritos*; los canales favoritos salen como categoría propia en Directo.
- **Filtros de contenido**: ocultar categorías a mano, por patrón (`AR*`, `*ADULT*`, `/regex/`), por alfabeto (árabe, cirílico…) o por prefijo de país detectado automáticamente.
- **Copia y sincronización** sin cuentas: código de un solo uso (cifrado AES-256, vía ntfy.sh, caduca en 3 h) o archivo.
- **Direcciones alternativas por lista**: si la principal falla (bloqueo del operador, caída), se
  prueban las alternativas y, si hace falta, cada VPN guardada con cada dirección hasta dar con una
  combinación que funcione; esa ruta se recuerda para el siguiente arranque.
- **VPN WireGuard integrada** para cuando el operador bloquea o corta el servidor de la lista
  (**Ajustes → VPN**): Cloudflare WARP con un botón (gratis, sin cuenta) o el `.conf` de Proton VPN
  gratis o de cualquier proveedor WireGuard. Solo pasa por el túnel el tráfico de TripleTV, sin
  drivers ni permisos de VPN del sistema. Modo *automático* (se activa sola si falla la conexión,
  reintenta y te avisa) o *siempre*. La configuración viaja cifrada con la sincronización por código.
- **Actualización automática** desde las releases de GitHub: aviso al abrir la app (una vez al día) o desde **Ajustes → TripleTV**; en Android abre el instalador, en Windows y en el AppImage de Linux se reemplaza y se reinicia sola.
- Listas guardadas 12 h en el aparato para arrancar al momento (**Ajustes → Recargar listas** las descarga de nuevo); directo en MPEG-TS o HLS.
- 15 fondos a elegir: nebulosas, synthwave, aurora boreal, planeta anillado, lluvia de estrellas, sala de cine, fondo marino, bosque de luciérnagas, ciudad de noche, agujero negro, luces bokeh… o liso.
- Tipografía Manrope (OFL), con todo el texto 2 puntos más grande.
- Interfaz manejable con mando de TV (D-pad, OK, Atrás, CH+/CH−), teclado y ratón. En la tele, los campos de texto no abren el teclado hasta que pulsas OK sobre ellos.
- Reproductor:
  - pistas de **audio** del stream, con idiomas preferidos que se eligen solos;
  - **subtítulos** incrustados, cargar un archivo `.srt/.ass/.vtt`, escribir el retraso a mano y **sincronizar como en VLC** (botones *Audio escuchado* y *Texto visto*, o teclas H y J); los subtítulos **suben al mostrar los controles** para no quedar tapados;
  - **saltar intro/créditos** (capítulos del archivo o intro marcada a mano una vez por serie);
  - botón **Volver** y, en Windows y Linux, **pantalla completa** (botón o doble clic);
  - **panel de información** del vídeo: códec, resolución, fps, frecuencia de la pantalla, decodificación por hardware, fotogramas perdidos, bitrate, audio y búfer;
  - **búsqueda de subtítulos en addons** a petición, desde el menú de subtítulos (no gasta cuota de las API si no la usas);
  - **salida de audio para equipos 2.0/2.1**: mezcla las pistas 5.1/7.1 a estéreo sin perder el canal central (la voz), con una opción de voz realzada y un *modo noche* que comprime el rango dinámico;
  - **reconexión automática** del directo y **siguiente episodio con cuenta atrás**;
  - zapping (↑/↓ en directo); **barra de avance** a la que se entra con ↑: con ←/→ mueves un marcador que acelera si mantienes pulsado y salta una sola vez al soltar; ±10 s y paso al siguiente episodio al acabar;
  - en Android TV, **frecuencia de la pantalla ajustada al vídeo** (23,976/25/50 Hz) para un movimiento fluido, y pausa al salir de la app;
  - subtítulos (y su retraso) guardados por título: al volver a verlo se cargan los mismos, sin buscar ni gastar cuota.
- **Addons**:
  - **OpenSubtitles** (integrado): API REST v1 de opensubtitles.com. Busca por TMDB/IMDb id, por
    título y por *hash* del archivo, que se calcula con dos peticiones HTTP Range y da
    subtítulos sincronizados con ese archivo exacto.
  - **TMDB** (fichas en español, reparto, tráiler, IMDb id exacto), **MDBList** (IMDb + Rotten Tomatoes + Metacritic + Letterboxd), **OMDb** (nota IMDb), **SubDL** y **OpenSubtitles.org** (más subtítulos), **Contenido similar**, **Saltar intro**.
  - **Addons remotos** que se instalan con una URL de `manifest.json` (protocolo de addons de
    Stremio, recurso `subtitles`). Para usarlos se convierte el TMDB id del panel a IMDb id.

## Configurar las valoraciones de IMDb

Los paneles Xtream no traen la nota de IMDb: su campo `rating` suele venir de TMDB y es la estrella gris que se muestra cuando no hay nota de IMDb. Para tener la de IMDb, pide una API key gratuita en omdbapi.com (1.000 consultas al día) y pégala en **Addons → Valoraciones IMDb (OMDb) → Ajustes**. Las notas se guardan en caché 30 días, así que cada título se consulta una sola vez.

## Configurar OpenSubtitles

1. Crea una cuenta en opensubtitles.com.
2. En tu perfil, ve a **API consumers** y crea una API key.
3. En la app: **Addons → OpenSubtitles → Ajustes** y pega la API key. Puedes añadir usuario y
   contraseña para tener más descargas al día.

## Desarrollo

Requiere Flutter (canal stable, la versión de `.github/workflows/release.yml`) y Go 1.24+ para
el túnel VPN (`tool/tunnel`, wireguard-go en espacio de usuario con un proxy HTTP local).
`tool/build_tunnel.sh [windows|linux|android]` lo compila donde cada build lo recoge; sin él la
app funciona igual, pero sin VPN.

```powershell
tool/build_tunnel.sh        # túnel VPN (una vez, o al cambiar tool/tunnel)
flutter run -d windows      # Windows
flutter run -d linux        # Linux (libgtk-3-dev, libmpv-dev, clang, cmake, ninja)
flutter run -d <id-tv>      # Android TV por adb (adb connect IP:5555)
flutter build windows       # release
flutter build apk --split-per-abi
flutter test
```

### Probar como en la tele, sin la tele

Un emulador de Android TV (1080p, misma densidad que la Shield) sirve para revisar navegación con
el mando, foco y diseño. La imagen x86_64 más cercana es Android TV 16
(`system-images;android-36;android-tv;x86_64`, con el emulador actualizado).

```bash
emulator -avd TripleTV_TV                       # el AVD: tv_1080p, android-tv x86_64
flutter build apk --split-per-abi --target-platform android-x64 [--dart-define=PERF=true]
adb -s emulator-5554 install -r build/app/outputs/flutter-apk/app-x86_64-release.apk
source tool/tv.sh; k DPAD_DOWN DPAD_CENTER; shot inicio   # mando y capturas
```

Con `--dart-define=PERF=true` la app escribe cada 5 s los tiempos de fotograma (`perf`). En el
emulador la GPU es simulada: los tiempos de dibujo solo valen medidos en la Shield.

### Publicar una versión

1. Sube `version:` en `pubspec.yaml` y `kAppVersion` en `lib/state/app_state.dart` (un test
   comprueba que coinciden).
2. `git tag vX.Y.Z && git push origin vX.Y.Z`.
3. La GitHub Action `Release` pasa los tests, compila los APK (arm64, armv7, x64), el zip de
   Windows y el AppImage de Linux (en Ubuntu 22.04, con `tool/package_appimage.sh`) y publica la release. Las apps instaladas la ofrecerán como actualización.

Los APK se firman con la clave de los secretos `ANDROID_KEYSTORE_BASE64` y
`ANDROID_KEYSTORE_PASSWORD`. En local se usa `android/key.properties`, que no se sube. Sin la
misma clave Android no deja actualizar, así que guárdala con copia de seguridad.

### Estructura

```
lib/
  main.dart                     arranque, tema, atajos del mando
  state/app_state.dart          perfiles, ajustes y conexión
  xtream/                       cliente player_api.php y modelos tolerantes
  addons/
    addon.dart                  interfaz de addon y capacidades (SubtitleProvider, IdResolver)
    addon_manager.dart          registro, ajustes, búsqueda, ranking y descarga
    os_hash.dart                hash de OpenSubtitles sobre HTTP Range
    builtin/opensubtitles_addon.dart
    remote/stremio_addon.dart
  player/                       pantalla del reproductor y panel de búsqueda de subtítulos
  core/vpn.dart                 túnel WireGuard: arranque, modos, Cloudflare WARP, proxy de la app
tool/tunnel/                    tvtunnel (Go): WireGuard en espacio de usuario + proxy HTTP local
  ui/                           pantallas y widgets enfocables
```

### Crear un addon integrado

Hereda de `Addon` e implementa `SubtitleProvider` (y, si quieres, `IdResolver`). Después regístralo
en `AddonManager.load()`. Sus ajustes se declaran con `settingDefs` y la pantalla de Addons los
muestra sin más código.

## Licencia

[GPL-3.0](LICENSE). Usa [media_kit](https://github.com/media-kit/media-kit) y libmpv/FFmpeg, y la
fuente Manrope (SIL Open Font License).
