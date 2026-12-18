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
- **Inicio «Para ti»**: arriba, un **banner con la imagen grande del título enfocado** (año, géneros, duración, nota y sinopsis); debajo, seguir viendo, canales favoritos y «Mis números», recordatorios, ver luego, mejor valoradas en IMDb, novedades y **filas inteligentes**: según la hora (terror y suspense por la noche, en familia el fin de semana), tus géneros más frecuentes y «de una sentada» (menos de 90 minutos).
- **Pantalla de inicio de Android TV**: un canal **«TripleTV: Seguir viendo»** con lo que dejaste a medias (y la fila del sistema en otros launchers); al elegirlo se abre TripleTV en ese título.
- **Progreso compartido entre aparatos** (**Ajustes → Copia y sincronización**): lo que dejas a medias en la tele se reanuda en el PC en el mismo minuto, y al revés. Va cifrado (AES-256) con una clave que solo tienen tus aparatos y se vincula al pasar los datos con el código.
- **Guía de programación** (EPG de Xtream):
  - en **Directo**, los canales con guía llevan la etiqueta **GUÍA** y lo que emiten ahora con su progreso;
  - la sección **Guía** es una rejilla de horarios con solo las categorías y canales que tienen guía;
  - al cambiar de canal, un **resumen al estilo de la tele por cable** (número, logo, hora, lo que se emite con horario, progreso, tiempo restante y sinopsis, y lo siguiente); la tecla **Info** del mando lo vuelve a mostrar;
  - los canales sin guía propia usan la de un **canal gemelo del mismo país** («ES: LA 1 HD» la de «M+: LA 1»), nunca la de otro país con otra programación;
  - **«Recordármelo»** en los programas que aún no han empezado: una campana en la guía, una fila en Inicio y, un minuto antes, un aviso con «Ver ahora» (con TripleTV abierta);
  - horas en la zona horaria del servidor (algunos paneles dan las marcas de tiempo desplazadas);
  - si una dirección de la lista no da la guía (hay espejos que responden con error), se pide a las otras.
- **Mis números**: asigna canales a números y ve directo a ellos tecleando el número; canal anterior.
- Directo, Películas y Series con categorías, filtro de texto, fichas y temporadas/episodios.
- **Géneros** en Películas y Series: una fila de géneros con cuántos hay de cada uno; al elegir uno se quedan encendidos sus pósters y se apagan los demás. Las tarjetas muestran año y género, y se pueden ver **agrupadas por año**.
- **Vista ampliada**: con el foco unos segundos sobre una película o serie (o el ratón encima) se ve en grande con su sinopsis.
- **Fichas** con botones compactos (el principal con texto, el resto iconos con su nombre debajo al enfocarlos):
  reproducir o reanudar, desde el principio, tráiler, otras fuentes, ver luego, favorito, visto y **buscar el título en todo el catálogo**;
  - **«En tu catálogo»**: las categorías donde está ese título (otro idioma, 4K…), con un clic a cada una;
  - **pistas de audio y subtítulos incluidos** en el archivo, leídas en segundo plano (idioma, 5.1, forzados, para sordos…).
- **Categorías fijadas** arriba del todo, en el orden en que las fijes.
- Portadas con **nota de IMDb** y año. Se puede ordenar por nota IMDb, por fecha de inclusión en la lista, por año de estreno o por nombre, y **filtrar por nota mínima**.
- **Menú con pulsación larga** (mantener OK o clic derecho): ver, favoritos, asignar número, ocultar la categoría, quitar del historial, marcar episodios como vistos hasta ese.
- **Buscador** global o por catálogo (Directo, Películas, Series), sin distinguir acentos, con la categoría de cada resultado.
  Una pestaña **Torrentio** busca películas y series que no están en tu lista (sin el addon instalado, explica cómo añadirlo).
  En Android, **búsqueda por voz** con el botón del micrófono.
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
  Atrás lleva primero al menú lateral; al subir por una lista vuelve a verse su cabecera.
- **Se ve igual en cualquier tele Android**: la interfaz se dibuja a 1280 puntos de ancho y se escala a la pantalla, sea cual sea la densidad que declare la tele; el menú lateral se encoge si la pantalla es más baja.
  **Ajustes → Margen de pantalla** (0–5 %) para teles que recortan los bordes.
- Reproductor:
  - pistas de **audio** del stream, con idiomas preferidos que se eligen solos;
  - **subtítulos** incrustados, cargar un archivo `.srt/.ass/.vtt`, escribir el retraso a mano y **sincronizar como en VLC** (botones *Audio escuchado* y *Texto visto*, o teclas H y J); los subtítulos **suben al mostrar los controles** para no quedar tapados;
  - **aspecto de los subtítulos** (**Ajustes → Aspecto de los subtítulos**, o *Aspecto…* en el panel de subtítulos del reproductor, que se ajusta viendo los subtítulos reales): tipografía (Manrope, Roboto, Open Sans, Atkinson Hyperlegible, Fira Sans estrecha, Noto Serif), tamaño, negrita, color, borde con grosor y color, sombra, fondo por línea o en recuadro con color y opacidad, y altura en la pantalla, con una muestra a escala que cambia al momento;
  - **saltar intro/créditos** (capítulos del archivo o intro marcada a mano una vez por serie);
  - botón **Volver** y, en Windows y Linux, **pantalla completa** (botón o doble clic);
  - **panel de información** del vídeo: códec, resolución, fps, frecuencia de la pantalla, decodificación por hardware, fotogramas perdidos, bitrate, audio y búfer;
  - **búsqueda de subtítulos en addons** a petición, desde el menú de subtítulos (no gasta cuota de las API si no la usas);
  - **salida de audio para equipos 2.0/2.1**: mezcla las pistas 5.1/7.1 a estéreo sin perder el canal central (la voz), con una opción de voz realzada y un *modo noche* que comprime el rango dinámico;
  - **reconexión automática** del directo y **siguiente episodio con cuenta atrás**;
  - **lista de canales sin salir del directo** (← o el botón «Canales»), con lo que emite cada uno;
  - zapping (↑/↓ en directo); **barra de avance** a la que se entra con ↑: con ←/→ mueves un marcador que acelera si mantienes pulsado y salta una sola vez al soltar; ±10 s y paso al siguiente episodio al acabar;
  - en Android TV, **frecuencia de la pantalla ajustada al vídeo** (23,976/25/50 Hz) para un movimiento fluido, que también se activa o desactiva desde *Información técnica* mientras ves algo; y pausa al salir de la app;
  - si la cuenta ya está en uso en otro aparato (límite de conexiones del proveedor), lo dice así en vez de un error técnico;
  - subtítulos (y su retraso) guardados por título: al volver a verlo se cargan los mismos, sin buscar ni gastar cuota;
  - si dejaste algo a medias viéndolo **desde otra fuente** (Torrentio…), al reanudar te dice desde cuál y te deja elegir: la misma, la de tu lista IPTV u otra.
- **Addons**:
  - **OpenSubtitles** (integrado): API REST v1 de opensubtitles.com. Busca por TMDB/IMDb id, por
    título y por *hash* del archivo, que se calcula con dos peticiones HTTP Range y da
    subtítulos sincronizados con ese archivo exacto.
  - **TMDB** (fichas en español, reparto, tráiler, IMDb id exacto), **MDBList** (IMDb + Rotten Tomatoes + Metacritic + Letterboxd), **OMDb** (nota IMDb), **SubDL** y **OpenSubtitles.org** (más subtítulos), **Contenido similar**, **Saltar intro**.
  - **Traducción automática (DeepL)**: si no hay subtítulos en tu idioma, ofrece los de otro idioma
    traducidos (marcados como traducción). Necesita una API key de DeepL (la gratuita sirve).
  - El español latino de OpenSubtitles (y sus otros códigos de español) cuenta como español.
  - **Addons remotos** que se instalan con una URL de `manifest.json` (protocolo de addons de
    Stremio): de **subtítulos**, de **fuentes** y de **catálogos** (ver más abajo). Para usarlos se
    convierte el TMDB id del panel a IMDb id.

## Fuentes y catálogos Stremio (Torrentio, Cinemeta…)

TripleTV habla el protocolo abierto de addons de Stremio. Con un addon de fuentes como Torrentio:

- **Otras fuentes** en las fichas de películas y episodios: lista de enlaces de los addons, con
  calidad, tamaño e idiomas; los que ya están en la caché del servicio de debrid (`[RD+]`) van
  primero. Sirve también cuando tu lista tiene el título pero va mal.
- **Explorar** (menú lateral, aparece con un addon de catálogos como Cinemeta): populares y
  novedades de cada catálogo, con su ficha; si el título está en tu lista IPTV se ofrece primero.
- **Pestaña Torrentio en el buscador**: busca en Cinemeta cualquier película o serie y abre su
  ficha con las fuentes y, en las series, sus temporadas y episodios.

Solo se reproducen **enlaces directos**: los addons de torrent sirven configurados con
**Real-Debrid** (o un servicio parecido), que convierte el torrent en un enlace HTTP. TripleTV no
descarga ni comparte torrents. Las claves que lleve la URL del addon no se muestran en pantalla, y
las fuentes pasan por la VPN de la app cuando está activa. Los filtros de contenido también se
aplican aquí.

Para instalar Torrentio: configúralo en torrentio.strem.fun con tu clave de Real-Debrid, copia la
URL del `manifest.json` que genera y pégala en **Ajustes → Addons → Instalar desde URL**. Todo esto
se puede apagar de golpe con el interruptor **Fuentes y catálogos Stremio** de la misma pantalla.

*Stremio es una marca de sus dueños; TripleTV no tiene relación con ellos y solo usa su protocolo de
addons, que es abierto.*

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
  player/                       reproductor, búsqueda y aspecto de subtítulos, pistas del archivo
  stremio/                      fuentes, catálogos (Explorar) y fichas de addons de Stremio
  core/vpn.dart                 túnel WireGuard: arranque, modos, Cloudflare WARP, proxy de la app
tool/tunnel/                    tvtunnel (Go): WireGuard en espacio de usuario + proxy HTTP local
  ui/                           pantallas y widgets enfocables
```

### Crear un addon integrado

Hereda de `Addon` e implementa `SubtitleProvider` (y, si quieres, `IdResolver`). Después regístralo
en `AddonManager.load()`. Sus ajustes se declaran con `settingDefs` y la pantalla de Addons los
muestra sin más código.

## Licencia

[GPL-3.0](LICENSE). Usa [media_kit](https://github.com/media-kit/media-kit) y libmpv/FFmpeg, y las
fuentes Manrope, Roboto, Open Sans, Atkinson Hyperlegible, Fira Sans Condensed y Noto Serif (SIL
Open Font License; licencias en `assets/fonts/subtitles`).
