# Notificaciones de Caudal (sin Firebase)

Caudal avisa de lo social sin Firebase ni Google Play Services. Este documento explica cómo funciona,
qué tan rápido llega cada aviso y qué hay que aplicar en Supabase.

## Qué avisa

| Tipo | Ejemplo | Canal de Android | Abre |
|---|---|---|---|
| Mensajes | «Beto: hola (+1 más)» (uno por chat) | Mensajes | ese chat |
| Solicitudes de amistad | «Fan quiere ser tu amigo en Caudal» | Amigos | Amigos › Solicitudes |
| Me gusta a tu perfil | «A Ana le gustó tu perfil» / «3 personas le dieron me gusta a tu perfil» | Tu perfil | tu perfil |
| Reacciones a tu nota | «Beto reaccionó 🔥 a tu nota» / «3 personas reaccionaron a tu nota» | Tu perfil | tu perfil |
| Etiquetas | «Ana te etiquetó en su historia» / «… en su nota» (hasta 3 sueltas; con más, una agrupada) | Tu perfil | el perfil de quien etiquetó |
| Canciones en tu mural | «Beto te dejó una canción en tu mural» (o «por tu cumple 🎂») | Tu perfil | tu perfil (mural) |
| Grupos | «Rockeros — Dani: hola (+2 más)» / «Te mencionaron en Rockeros» (`@usuario`) | Grupos | ese grupo |
| Resumen semanal | «Esta semana 3 personas vieron tu perfil, 1 escuchó tu música» (domingo desde las 18:00 y lunes, hora de Lima) | Tu perfil | tu perfil |
| Nuevos seguidores (v5) | «Ana empezó a seguirte» / «Ana y Beto…» / «Ana y 3 más empezaron a seguirte» | Amigos | su perfil (uno) o tu lista de seguidores (varios) |
| Juegos (v5) | «Beto te retó a Adivina la canción», «Partida nueva en Rockeros», «Te toca votar el duelo de hoy» (máx. 1 al día, 10:00–22:00 de Lima), «Ganaste una insignia: …» | Juegos | Adivina, Duelos o Jugar |
| Momento Caudal (v5) | «¡Es el Momento Caudal! Comparte lo que suena en 2 minutos» (una vez al día, hora sorpresa) | Momento Caudal | Momentos de hoy |
| En vivo (v5) | «Beto está en vivo: Rock de viernes» (solo si la emisora está instalada en la base) | En vivo | su perfil (hasta que exista la página de la emisora) |
| Música nueva (v6) | «Beto subió “Luna” · Escúchala en Caudal» / «Beto subió 3 canciones nuevas» (a sus seguidores y amigos); al resto, como mucho «Música nueva en la comunidad: 5 canciones de 3 personas» una vez al día | Música nueva | Comunidad con esa canción (o lo nuevo de esa persona) arriba |

Reglas:
- **Una sola vez por evento**: el servidor manda cursores (me gusta, reacciones, mural, resumen) y el teléfono
  recuerda el último mensaje avisado de cada chat y grupo, y a quién ya avisó (quien quita y vuelve a dar me
  gusta no repite).
- **Agrupado**: una notificación por tipo (me gusta, reacciones, mural) o por chat/grupo, que se reemplaza.
  Cuando lees el chat o el grupo, su notificación se quita sola en la siguiente revisión.
- **Bloqueos**: quien está bloqueado (en cualquier sentido) no genera avisos ni sale en ellos (lo filtra el
  servidor).
- **Interruptores**: Ajustes › Notificaciones dentro de Caudal (Android) apaga cada tipo; además cada canal
  se puede apagar en los ajustes de Android. En grupos hay «solo si me mencionan».
- Primera vez: no llegan avisos viejos de me gusta, reacciones ni mural (solo se toma nota del punto de partida).

## Qué tan rápido llega

| Situación (Android) | Cuándo llega |
|---|---|
| Caudal abierta y a la vista | al momento (1–2 s), como aviso que baja desde arriba (foto, nombre, mensaje, «Responder») |
| Música sonando de fondo | al momento (1–2 s), como notificación |
| Caudal cerrada con **Avisos al instante** encendido | al momento (normalmente 1–5 s; en reposo profundo puede tardar hasta el siguiente latido, ~45 s) |
| Caudal cerrada, sin Avisos al instante | en unos 15 min (WorkManager; Android puede alargarlo en reposo o ahorro de batería) |
| Al salir de Caudal (pasa a segundo plano) | una revisión en el acto |
| Sin internet y vuelve la conexión | una revisión en cuanto hay red (también con la app cerrada) |
| Escritorio (Windows), abierta o en la bandeja | cada 45 s, como notificación de Windows |
| iPhone | sin cambios: solo mensajes y solicitudes, cuando iOS deja (usa la función vieja) |

«Al momento» depende de que Supabase Realtime entregue el ping (ver «Riesgos»). Si no lo entrega, la
conexión pasa sola al plan B: una consulta por minuto mientras la conexión siga caída.

## Cómo funciona

```
 cosa que pasa (mensaje, like, …)
        │ disparador (notificaciones_v2.sql)
        ▼
 realtime.send('{}', 'novedad', 'av-<sha256 del token>')   ← ping VACÍO, sin nombres ni textos
        │ (WebSocket Realtime, solo si hay conexión abierta)
        ▼
 ConexionAtenta.kt ──► ProcesadorNovedades.revisar()
 RevisorNovedades.kt (cada 15 min, al ir a 2.º plano, al volver la red) ──┘
        │
        ▼
 FuenteSondeo.kt: rpc/novedades_dispositivo_v6 (o v5, v4, v3, v2)(token, cursores) → novedades nuevas, agrupadas
        │ filtro: interruptores de Ajustes › Notificaciones (AjustesAviso)
        ▼
 Presentador: app a la vista → aviso dentro (PuenteNovedades → armazón)
              si no          → notificación de Android (NotificacionesCaudal.kt, canales separados)
```

- **De dónde llega** (fuente) y **cómo se muestra** (presentador) están separados (`Novedades.kt`): otra
  fuente (por ejemplo un push) solo tendría que llamar a `ProcesadorNovedades.recibir(...)`.
- La conexión con Realtime (`ConexionAtenta.kt`) se abre solo mientras hay un motivo: la app a la vista, música
  sonando, o el servicio «Avisos al instante». Protocolo Phoenix: `phx_join` al tema
  `realtime:av-<hash>`, latido cada 25 s, reconexión con espera creciente (2 s … 5 min) y al momento cuando
  vuelve la red.
- El tema sale de `sha256('caudal-aviso:' || token)`: no se puede adivinar sin el token del dispositivo, y aun
  así solo trae pings vacíos. Lo que se avisa siempre se pide con el token (`novedades_dispositivo_v2`).
- En grupos, el disparador solo hace ping al miembro que aún no tenía nada sin leer en ese grupo (primer mensaje
  de una racha) o al que mencionan: un grupo grande no manda un ping por mensaje a cada miembro.

### Mensajes como en WhatsApp (Android)

- `novedades_dispositivo_v4` (= v3 + extras, `etiquetas_y_respuestas.sql`): cada chat trae `foto_url` del otro y
  `recientes` (hasta 6 sin leer, del más viejo al más nuevo: `{texto, ms}`); cada grupo trae `recientes` con
  `{autor, foto_url, texto, ms}`; y llegan las `etiquetas` nuevas `[{id, tipo: historia|nota, usuario, nombre,
  foto_url}]` con su cursor (`cursores.etiquetas`). `FuenteSondeo.kt` pide v4 y, si falla, v3 y luego v2.
- **Notificación de conversación** (`NotificacionesCaudal.kt`): `MessagingStyle` con «Tú» y los recientes, cada
  uno con su persona (en grupos, el autor de cada mensaje; título = nombre del grupo). Fotos redondas
  (`FotosAviso.kt`): se bajan con plazo corto (4 s por foto, 6 s en total), se guardan en la caché por hash de
  la url (24 h) y, si no hay foto o falla, un círculo de color con la inicial. Nunca en el hilo principal.
  Sin `recientes` (servidor viejo) sale el texto de siempre, sin acciones.
- **Responder** escribiendo en la notificación (RemoteInput, respuestas sugeridas de Android) y **Marcar como
  leído**: `RespuestaAviso.kt` (receptor no exportado) llama `rpc/responder_desde_aviso(p_token, p_tipo, p_id,
  p_texto)` → `{ok, id}` o `rpc/leer_desde_aviso(p_token, p_tipo, p_id)`, con la clave publicable y el token del
  dispositivo (sin sesión). Si se envía, la notificación se rehace con tu mensaje como «Tú» sin volver a sonar y
  el cursor del chat/grupo sube hasta tu mensaje (el servidor además lo deja leído, así que en la siguiente
  revisión la notificación se retira sola). Si falla, la conversación muestra «No se pudo enviar «…»: motivo»
  (el `message` del error 400) y se puede volver a responder. Lo que muestra cada notificación se guarda en
  las preferencias `caudal_avisos_conv` para poder rehacerla (se borra al retirarla o al cerrar sesión).
- **Atajo de conversación** (`ShortcutInfoCompat` de larga vida con la persona): Android 11+ la pone en la sección
  «Conversaciones», como WhatsApp. Protegido: si falla, la notificación sale igual.
- **Con la app abierta**: `PuenteNovedades` manda además `nombre`, `usuario`, `foto_url`, `conv_tipo`, `conv_id`,
  `es_grupo` y `recientes`; la app (`lib/ui/aviso_arriba.dart`) enseña un aviso que baja desde arriba: foto
  redonda, nombre en negrita (en grupos «Grupo · Autor»), el mensaje en 2 líneas y la hora. Se va solo a los
  5 s, se descarta deslizando hacia arriba, tocarlo abre la conversación, y «Responder» despliega un campo
  ahí mismo (mientras escribes no se cierra) que envía con la sesión de la app y dice «Enviado» o el error. Si
  llegan varios, el último con «+N». Likes, etiquetas, etc.: el mismo aviso, sin «Responder».
- Interruptor nuevo en Ajustes › Notificaciones: **Etiquetas** (clave `etiquetas`, encendido por defecto).

### v5: seguidores, juegos, Momento Caudal y en vivo (`novedades_v5.sql`)

`novedades_dispositivo_v5` = v4 + estos campos (v2, v3 y v4 no cambian). `FuenteSondeo.kt` pide v5 → v4 → v3 → v2.

| Campo | Qué trae | Cursor |
|---|---|---|
| `seguidores` + `seguidores_total` | `[{id, usuario, nombre, foto_url}]` (hasta 20) de `seguidores_avisos`, sin bloqueos, solo si aún te sigue y nunca un menor que no es tu amigo; se marca `enviado = true` | `seguidores` (id) |
| `juegos.retos` | duelos de Adivina que te mandaron `[{id, usuario, nombre, foto_url}]` | `juegos` (id de `juegos_adivina`) |
| `juegos.grupos` | partidas nuevas de tus grupos `[{id, grupo, grupo_nombre, usuario, nombre}]` (no las tuyas) | `juegos` |
| `juegos.votar` | `{cuantos}` si hay duelos abiertos sin tu voto, de 10:00 a 22:00 de Lima (`aviso_votar`) | `juegos_votar` (el día) |
| `juegos.insignias` | `[{clave, juego, titulo, detalle}]` | `juegos_insignias` (fecha) |
| `momento` | `{dia, empezo, a_tiempo_hasta, ahora}` mientras el Momento está activo (hasta 2 h después de empezar) y no publicaste | `momento` (el día) |
| `en_vivo` | `[{usuario, nombre, foto_url, emisora_id, titulo, empezo}]` de `emisoras_avisos_para(uuid)` si existe (se comprueba con `to_regprocedure`; si no existe o falla, `[]`) | ninguno: el teléfono recuerda cada `emisora_id` |

- Ping al instante (disparadores nuevos, sin editar los archivos de origen): al seguir (`seguidores_avisos`), al
  crear un reto o una partida de grupo (`juegos_adivina`; a los miembros, máx. 200) y al ganar una insignia
  (`juegos_insignias`).
- Primera vez (sin cursor): seguidores, juegos e insignias solo toman el punto de partida.
- Android: canales nuevos **Juegos**, **Momento Caudal** (importancia alta) y **En vivo**; los seguidores van en
  **Amigos**. Interruptores nuevos en Ajustes › Notificaciones: `seguidores`, `juegos`, `momento`, `en_vivo`
  (encendidos por defecto). Con la app abierta salen arriba como los demás (el Momento y los juegos sin persona,
  con un icono). Hasta 3 retos, partidas o emisoras sueltos; con más, uno agrupado.
- Enlaces: `ir=seguidor&usuario=…`, `ir=seguidores`, `ir=jugar&juego=adivina|duelos|insignias`, `ir=momento`,
  `ir=emisora&id=…&usuario=…` (abre el perfil mientras no exista la página de la emisora).

### v6: música nueva de la comunidad (`musica_nueva_avisos.sql`)

`novedades_dispositivo_v6` = v5 (la que haya, también la de `tono_donador.sql`) + `musica` y `musica_resumen`
(v2…v5 no cambian). `FuenteSondeo.kt` pide v6 → v5 → v4 → v3 → v2; el escritorio, v6 → v3 → v2.

- **Cuándo**: solo cuando la canción QUEDA publicada: al subirla quien publica sin revisión (fundadores y
  moderadores) o cuando un moderador la aprueba. Subirla en espera no avisa; rechazarla tampoco; una canción
  reportada que se vuelve a aprobar no avisa otra vez (cada canción, una vez en su vida: tabla `musica_nueva`,
  la llena un disparador sobre `canciones_subidas`).
- **A quién (con nombre)**: sus seguidores (`seguidores.sql`) y sus amigos (`social.sql`); nunca a uno mismo ni con
  bloqueo; si quien sube es menor, solo a sus amigos.
- **Al resto**: un resumen sin nombres como mucho una vez al día, de 18:00 a 21:59 de Lima, si hubo al menos 3
  canciones en 24 h de personas mayores de edad (sin contar las tuyas, las de quien ya te avisamos ni las de
  alguien con bloqueo). Sin ping: llega con la revisión normal del teléfono.
- **Ping al instante**: solo a seguidores y amigos (máx. 1000), solo con la primera canción de una tanda (si la
  misma persona publicó otra en los últimos 30 min, no se despierta a nadie otra vez) y nunca a quien ya llegó a
  su tope del día.
- **Anti-spam**: una notificación por persona (`idMusica(usuario)`), que se reemplaza si sube más («Beto subió 3
  canciones nuevas»: `total` = lo que publicó en las últimas 6 h); con más de 3 personas a la vez, una sola
  agrupada. **Tope**: música de como mucho 5 personas distintas al día por destinatario
  (`musica_nueva_entregas`); más canciones de alguien ya avisado hoy no gastan tope; lo que pasa del tope se salta.
- Campos: `musica` = `[{usuario, nombre, foto_url, nuevas, total, canciones: [{id, titulo, artista}]}]`,
  `musica_resumen` = `{canciones, personas}` o null. Cursores `musica` (id) y `musica_resumen` (el día). La
  primera vez solo se toma el punto de partida.
- Al tocar: `ir=musica&id=…&usuario=…` (una canción), `ir=musica&usuario=…` (varias) o `ir=musica` (agrupado o
  resumen) → Comunidad, con lo recomendado arriba (`musica_nueva_ver(p_usuario, p_id)`, mismas columnas que
  `explorar_subidas`). No empieza a sonar sola.
- Android: canal nuevo **Música nueva** e interruptor **Música nueva** (clave `musica`, encendido por defecto).
  Escritorio: tipo `musica` (globo de Windows que abre Comunidad).

### Tonos de donadores (`tono_donador.sql`)

- El donador elige un tono en Beneficios de donador (con escucha previa; con candado para quien no es donador).
  Se guarda en `perfiles.tono_aviso` (lista cerrada `tonos_aviso_validos()`; sin beneficios vigentes no se
  escribe y lo guardado se conserva). `mi_tono_aviso()` devuelve `{tono, puede}`.
- `tono_donador.sql` **redefine** `novedades_dispositivo_v5` con la misma salida + `tono` (clave o null): en cada
  chat (el del otro), en cada reciente de grupo (el de su autor) y en cada grupo (el del último autor). Solo sale
  si quien escribe tiene beneficios vigentes ahora.
- Android: un canal por tono («Mensajes · tono Gota»…, grupo «Tonos de donadores», importancia alta, sonido de
  `res/raw/tono_<clave>.ogg`). El mensaje sale en el canal del tono salvo que quien recibe haya apagado **Tonos
  de donadores** (clave `tonos_donador`, encendido por defecto), tenga silenciado/apagado el canal normal
  (Mensajes o Grupos) o haya apagado ese canal de tono o el grupo entero (entonces sale en el normal). Un canal de
  tono silenciado se respeta. Si un sonido cambia, subir la versión del id del canal (`app.caudal.tono1.*`).
- Los sonidos son síntesis propias: `python herramientas/generar_tonos_aviso.py` (también copia a `assets/tonos/`).

### Momento Caudal: cómo llega a la hora sin pg_cron (`momento_caudal.sql`)

- La hora se sortea en la base (10:00:00–21:59:59 de Lima) la primera vez que alguien pregunta por ese día y
  se guarda en `momento_dias`, que nadie puede leer. Ninguna función la dice antes de que llegue.
- **Anuncio por «el primero que pregunta»**: `momento_anunciar()` corre dentro de `novedades_dispositivo_v5` y de
  `momento_estado()`. La primera llamada después de la hora marca el día como anunciado (una sola vez, con
  `update … where anunciado is null`) y manda el ping vacío a TODOS los dispositivos (hasta 20 000). Con
  muchos usuarios, alguien revisa casi siempre en segundos (WorkManager cada ~15 min por teléfono, apps
  abiertas, plan B por minuto). Si la base tiene pg_cron, además se programa `momento_tic()` cada minuto y
  entonces el anuncio sale como mucho ~1 min tarde.
- **No hay alarma local en Android**, a propósito: para programarla, la app tendría que saber la hora antes, y
  eso es justo lo que el Momento esconde (se podría preparar la publicación). El servidor no la revela antes.
- Riesgo con pocos usuarios y sin pg_cron: si nadie revisa durante un rato, el anuncio llega tarde (hasta que
  algún teléfono revise). Lo que cuenta para «a tiempo» son los 2 min desde la hora del servidor, no desde que
  te llegó el aviso (como BeReal); quien llega tarde publica igual, marcado «tarde».
- App: tarjeta en Inicio (`TarjetaMomentoInicio`) mientras está activo, con la cuenta atrás de 2:00 calculada
  con la hora del servidor (`ahora`); pantalla «Momentos de hoy» (`MomentoPagina`) para compartir (lo que suena o
  una canción elegida + texto de 80) y el feed, bloqueado hasta compartir el tuyo; la racha en el perfil
  (`RachaMomentoPerfil`).

### «Avisos al instante» (Android, versión directa)

- Ajustes › Notificaciones › «Avisos al instante», **apagado por defecto**. Al encenderlo, si falta algo,
  sale la guía: 1) permitir notificaciones, 2) quitar la restricción de batería, 3) en Xiaomi, Huawei/Honor,
  Oppo/Realme/OnePlus, Vivo y Samsung, «Inicio automático» (botón a su ajuste; «Ya lo hice» porque no se puede
  leer). Las casillas se marcan solas al volver a Caudal.
- `ServicioAtento.kt`: servicio en primer plano propio (no depende de Flutter ni del servicio de música), tipo
  `specialUse` (no `dataSync`, que en Android 15 tiene tope de 6 h). Notificación fija en el canal «Avisos al
  instante» de importancia mínima (plegada, sin sonido) con «Apagar».
- Con la pantalla apagada los relojes normales se duermen: `AlarmaAtenta` despierta el teléfono ~cada 45 s
  un instante (máx. 8 s) para el latido. Arranca al encenderlo, al abrir la app, tras reiniciar el teléfono
  (`BOOT_COMPLETED`, permitido para `specialUse`) y al actualizar Caudal (`MY_PACKAGE_REPLACED`). Se apaga al
  cerrar sesión o con el interruptor.
- Solo en la versión «directo» (el servicio, el permiso `FOREGROUND_SERVICE_SPECIAL_USE` y los receptores
  están en `android/app/src/directo/AndroidManifest.xml`). En la de Play el interruptor no sale.
- La guía también aparece sola al abrir Caudal (una vez por sesión, nunca en la primera apertura, no encima de
  otra hoja): «Ahora no» la aparta 7 días y a la tercera ya no sale sola. Si el modo estaba encendido y falta un
  permiso, sale «Tus avisos al instante están pausados — Arreglar».

### Gasto estimado (estimación, no medido en un teléfono real)

- Conexión abierta: un latido de ~60–100 bytes cada 25 s con la pantalla encendida, y ~cada 45 s con la
  pantalla apagada → ~3 MB al mes. Cada aviso: una consulta de ~1–3 KB.
- Batería con «Avisos al instante»: ~1 900 despertares cortos al día (alarma de 45 s). Del orden de 1–3 % de
  batería al día según el teléfono. Sin el modo, no hay conexión con la app cerrada (solo WorkManager).
- Con la app abierta o con música sonando, la conexión casi no suma: el proceso ya está despierto.
- Plan B (Realtime caído): una consulta por minuto (~2–4 MB al mes) mientras siga caído.

### Escritorio (Windows)

`escritorio/descargador/notificaciones.py` + `ui/notificaciones_ui.py`: con sesión abierta y Caudal abierta o
en la bandeja, cada 45 s pregunta `novedades_dispositivo_v6` (o v3/v2) con su propio token de dispositivo y enseña el
globo de la bandeja (notificación de Windows). Clic → Caudal al frente en Mensajes, Grupos, Amigos, tu perfil o Comunidad (música nueva).
En el menú de la bandeja: «Avisos de mensajes y amigos» (apagar/encender). El escritorio ocupa uno de los 5
dispositivos por cuenta de `dispositivos_aviso`.

## Qué aplicar en Supabase (en orden)

1. (ya aplicados) `esquema.sql`, `social.sql`, `grupos.sql`, `perfil_social.sql`, `notificaciones_dispositivo.sql`.
2. **`notificaciones_v2.sql`** — nuevo, solo añade: `aviso_tema`, `aviso_al_instante`, `texto_menciona`,
   `novedades_dispositivo_v2` y 6 disparadores (`mensajes`, `amigos`, `likes_perfil`, `notas_reacciones`,
   `mural_perfil`, `grupo_mensajes`). Se puede ejecutar dos veces. **No cambia** `novedades_dispositivo` (la
   usan las apps instaladas y el iPhone).
3. **`etiquetas_y_respuestas.sql`** (ya aplicado): etiquetas en historias y notas, `novedades_dispositivo_v4`,
   `responder_desde_aviso` y `leer_desde_aviso`.
4. **`momento_caudal.sql`** (nuevo, sin aplicar): Momento Caudal. Después de `seguidores.sql`.
5. **`novedades_v5.sql`** (nuevo, sin aplicar): `novedades_dispositivo_v5` y los pings de seguidores y juegos.
   Después de `etiquetas_y_respuestas.sql`, `seguidores.sql`, `juegos_musicales.sql` y `momento_caudal.sql`.
   Si más tarde se aplica el SQL de la emisora, `en_vivo` empieza a llegar solo (no hace falta reaplicar).
6. **`tono_donador.sql`** (nuevo, sin aplicar): tonos de donadores. DESPUÉS de `premium.sql` y
   `novedades_v5.sql`; si se vuelve a pegar `novedades_v5.sql`, hay que volver a pegar este (si no, la v5
   sigue funcionando pero sin `tono`).
7. **`musica_nueva_avisos.sql`** (nuevo, sin aplicar): música nueva (`novedades_dispositivo_v6`, el disparador
   sobre `canciones_subidas` y `musica_nueva_ver`). DESPUÉS de `novedades_v5.sql` (y de `moderadores_modulos.sql`);
   da igual si antes o después de `tono_donador.sql`. Se puede ejecutar dos veces.
8. Realtime debe estar habilitado en el proyecto (ya lo usan «Escuchar juntos» y los grupos).

Pruebas: `node supabase/pruebas/notificaciones_v2.prueba.mjs`, `novedades_v5.prueba.mjs` y
`momento_caudal.prueba.mjs`, `tono_donador.prueba.mjs`, `musica_nueva_avisos.prueba.mjs` (PGlite, con
`realtime.send` falso).

## Riesgos y lo que falta probar en un teléfono real

- No se pudo comprobar de punta a punta que un `realtime.send(..., private => false)` desde un disparador llegue
  a un canal público con la clave publicable (en la base real existe `realtime.send`; las pruebas lo simulan).
  Si no llegara, el servicio cae al plan B (consulta por minuto) y sigue funcionando, con más gasto.
- Fabricantes muy agresivos (Xiaomi, Huawei…) pueden matar el servicio aunque tenga la exención: por eso el
  paso de «Inicio automático». Si lo matan, queda el revisor de 15 min.
- La alarma de 45 s en reposo profundo: Android 12+ limita las alarmas «allow while idle»; si el teléfono la
  espacia más, el latido se retrasa, Realtime cierra la conexión y se recupera en el siguiente despertar
  (aviso con más retraso, no perdido: al reconectar siempre se revisa).
- Sin probar en teléfono real: la notificación de conversación (fotos, «Responder» desde la notificación, «Marcar
  como leído», la sección «Conversaciones» de Android 11+) y el aviso de arriba con la app abierta.
- Sin probar en teléfono real: el aviso «Beto subió …» (canal Música nueva, foto, reemplazo al subir más) y que
  al tocarlo Comunidad enseñe arriba la canción recomendada.
- Sin probar en teléfono real: que cada canal de tono suene con su .ogg y que el canal cambie bien al
  desactivar «Tonos de donadores» o silenciar Mensajes/Grupos.
- Sin probar en teléfono real: arranque tras reiniciar, Android 14/15 con `specialUse`, la guía en cada marca
  (las pantallas internas de «Inicio automático» cambian entre versiones; si no existe, se abre la información
  de Caudal), y el gasto real de batería.
