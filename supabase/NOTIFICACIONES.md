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
| Canciones en tu mural | «Beto te dejó una canción en tu mural» (o «por tu cumple 🎂») | Tu perfil | tu perfil (mural) |
| Grupos | «Rockeros — Dani: hola (+2 más)» / «Te mencionaron en Rockeros» (`@usuario`) | Grupos | ese grupo |
| Resumen semanal | «Esta semana 3 personas vieron tu perfil, 1 escuchó tu música» (domingo desde las 18:00 y lunes, hora de Lima) | Tu perfil | tu perfil |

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
| Caudal abierta y a la vista | al momento (1–2 s), como aviso dentro de la app con «Ver» |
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
 FuenteSondeo.kt: rpc/novedades_dispositivo_v2(token, cursores) → novedades nuevas, agrupadas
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
en la bandeja, cada 45 s pregunta `novedades_dispositivo_v2` con su propio token de dispositivo y enseña el
globo de la bandeja (notificación de Windows). Clic → Caudal al frente en Mensajes, Grupos, Amigos o tu perfil.
En el menú de la bandeja: «Avisos de mensajes y amigos» (apagar/encender). El escritorio ocupa uno de los 5
dispositivos por cuenta de `dispositivos_aviso`.

## Qué aplicar en Supabase (en orden)

1. (ya aplicados) `esquema.sql`, `social.sql`, `grupos.sql`, `perfil_social.sql`, `notificaciones_dispositivo.sql`.
2. **`notificaciones_v2.sql`** — nuevo, solo añade: `aviso_tema`, `aviso_al_instante`, `texto_menciona`,
   `novedades_dispositivo_v2` y 6 disparadores (`mensajes`, `amigos`, `likes_perfil`, `notas_reacciones`,
   `mural_perfil`, `grupo_mensajes`). Se puede ejecutar dos veces. **No cambia** `novedades_dispositivo` (la
   usan las apps instaladas y el iPhone).
3. Realtime debe estar habilitado en el proyecto (ya lo usan «Escuchar juntos» y los grupos).

Pruebas: `node supabase/pruebas/notificaciones_v2.prueba.mjs` (PGlite, con `realtime.send` falso).

## Riesgos y lo que falta probar en un teléfono real

- No se pudo comprobar de punta a punta que un `realtime.send(..., private => false)` desde un disparador llegue
  a un canal público con la clave publicable (en la base real existe `realtime.send`; las pruebas lo simulan).
  Si no llegara, el servicio cae al plan B (consulta por minuto) y sigue funcionando, con más gasto.
- Fabricantes muy agresivos (Xiaomi, Huawei…) pueden matar el servicio aunque tenga la exención: por eso el
  paso de «Inicio automático». Si lo matan, queda el revisor de 15 min.
- La alarma de 45 s en reposo profundo: Android 12+ limita las alarmas «allow while idle»; si el teléfono la
  espacia más, el latido se retrasa, Realtime cierra la conexión y se recupera en el siguiente despertar
  (aviso con más retraso, no perdido: al reconectar siempre se revisa).
- Sin probar en teléfono real: arranque tras reiniciar, Android 14/15 con `specialUse`, la guía en cada marca
  (las pantallas internas de «Inicio automático» cambian entre versiones; si no existe, se abre la información
  de Caudal), y el gasto real de batería.
