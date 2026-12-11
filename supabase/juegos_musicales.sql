-- ================================================================ Caudal: juegos musicales («Jugar»)
-- Tres juegos para la sección «Jugar» de la Comunidad:
--
--   1. «Adivina la canción»: suena un fragmento de 5 s y se elige entre 4 opciones (título — artista).
--      Modos: solo, duelo 1 contra 1 con un amigo (asíncrono: las MISMAS 10 preguntas para los dos) y
--      partida de un grupo de Caudal (cualquier miembro la juega durante 24 h). Las preguntas salen de lo
--      más popular en Caudal, de lo que escuchan tus amigos o de un género. Puntos por acierto, rapidez y
--      racha; ranking semanal (amigos y global) e insignias.
--   2. «Duelos de canciones»: torneo semanal de 8 canciones (cuartos lunes-martes, semifinales
--      miércoles-jueves, final viernes-domingo, hora de Lima). Un voto por cuenta en cada duelo; el
--      porcentaje se ve después de votar. Las canciones salen de las que propuso la comunidad la semana
--      anterior y, si no alcanzan, de las más populares.
--   3. «Retos de escucha»: 4 retos por semana (2 de escuchar y 2 de comunidad) con barra de progreso.
--      El progreso lo calcula ESTA base con lo que ya guarda (escuchas sincronizadas, me gusta, mensajes,
--      partidas y votos), no con un número que mande la app.
--
-- Antitrampas (la app no decide nada):
--   · La base guarda las preguntas con su respuesta y nunca la manda antes de responder.
--   · El tiempo lo mide la base: desde que se piden las opciones hasta la respuesta (con 20 s como
--     mucho para que cargue el audio antes de empezar a contar). Pasados 15 s (+2 de margen de red)
--     la respuesta cuenta como fallo. Las preguntas van en orden y no se puede volver a una.
--   · Un voto por cuenta y por duelo (clave primaria), solo mientras el duelo está abierto.
--   · Hasta 40 partidas nuevas al día por cuenta.
--
-- Privacidad:
--   · Rankings públicos (global): una persona sale con su nombre solo ante sí misma, sus amigos o, si es
--     MAYOR de edad con perfil público, ante todos. Los menores (que nunca tienen perfil público) y los
--     perfiles privados salen como «Un oyente de Caudal» ante desconocidos. Así un menor compite igual
--     sin que un extraño sepa quién es.
--   · Dentro de una partida de grupo se ven los nombres de los miembros (igual que en el chat del grupo).
--   · Bloqueos (bloqueo_entre / hay_bloqueo): no se puede retar a quien tiene un bloqueo de por medio,
--     y en rankings y partidas de grupo no aparece nadie con bloqueo.
--   · Duelos de canciones: no se muestra quién propuso ni quién votó; solo cifras.
--
-- Avisos (no se tocan aquí; quedan los datos listos):
--   · juegos_pendientes() devuelve los duelos de Adivina que esperan mi turno y las partidas abiertas de
--     mis grupos que no he jugado (para un globo o un aviso). Los retos nuevos se ven en
--     juegos_adivina (modo 'duelo', rival = la persona, creada).
--   · Las insignias nuevas quedan en juegos_insignias con su fecha (ganada).
--
-- Se pega en el SQL Editor de Supabase DESPUÉS de esquema.sql, social.sql, perfil_social.sql y grupos.sql.
-- Solo AÑADE (no cambia nada de lo de antes) y se puede repetir sin romper nada.
-- Pruebas: supabase/pruebas/juegos_musicales.prueba.mjs.

-- ================================================================ 1. ayudas comunes
-- El lunes (hora de Lima) de la semana de ese instante, y cuándo empieza y termina esa semana.
create or replace function public.juego_semana_de(p_t timestamptz)
returns date language sql stable set search_path = public as $$
    select date_trunc('week', (p_t at time zone 'America/Lima'))::date;
$$;
create or replace function public.juego_inicio(p_semana date)
returns timestamptz language sql stable set search_path = public as $$
    select (p_semana::timestamp) at time zone 'America/Lima';
$$;
create or replace function public.juego_fin(p_semana date)
returns timestamptz language sql stable set search_path = public as $$
    select ((p_semana + 7)::timestamp) at time zone 'America/Lima';
$$;

-- Minúsculas sin tildes (como plano() de la app).
create or replace function public.juego_plano(p text)
returns text language sql immutable as $$
    select translate(lower(coalesce(p, '')), 'áàäâãéèëêíìïîóòöôõúùüûñç', 'aaaaaeeeeiiiiooooouuuunc');
$$;

-- Una canción limpia desde los datos de una pista de Caudal (nunca rutas ni datos de más).
create or replace function public.juego_cancion(p_vid text, d jsonb)
returns jsonb language sql immutable set search_path = public as $$
    select jsonb_build_object(
        'video_id', p_vid,
        'titulo', left(coalesce(nullif(btrim(d ->> 'titulo'), ''), 'Sin título'), 200),
        'artista', left(coalesce(nullif(btrim(d ->> 'artista'), ''), d -> 'artistas' -> 0 ->> 'nombre', ''), 200),
        'miniatura', case when coalesce(d ->> 'miniatura', '') ~ '^https://(i[0-9]?\.ytimg\.com|lh[0-9]\.googleusercontent\.com|yt[0-9]\.ggpht\.com)/[^[:space:]"''<>]*$'
                          and length(d ->> 'miniatura') <= 500
                          then d ->> 'miniatura' else 'https://i.ytimg.com/vi/' || p_vid || '/hqdefault.jpg' end,
        'duracion', case when coalesce(d ->> 'duracion', '') ~ '^[0-9]{1,5}(\.[0-9]+)?$'
                         then least(86400, (d ->> 'duracion')::numeric)::int else 0 end);
$$;

-- ---------------------------------------------------------------- géneros
-- La MISMA lista que lib/nucleo/generos.dart (y escritorio/descargador/generos.py); la prueba
-- juegos_musicales.prueba.mjs comprueba que sean iguales. (orden del género, género, palabra)
create or replace function public.juego_generos_palabras()
returns table (orden int, genero text, palabra text) language sql immutable as $$
    values
           (1, 'cumbia', 'cumbia'), (1, 'cumbia', 'chicha'), (1, 'cumbia', 'grupo 5'),
           (1, 'cumbia', 'corazon serrano'), (1, 'cumbia', 'agua marina'), (1, 'cumbia', 'armonia 10'),
           (1, 'cumbia', 'chacalon'), (1, 'cumbia', 'juaneco'), (1, 'cumbia', 'papillon'),
           (1, 'cumbia', 'pintura roja'), (1, 'cumbia', 'grupo aliado'), (1, 'cumbia', 'los angeles azules'),
           (1, 'cumbia', 'sonora dinamita'), (1, 'cumbia', 'la sonora'), (1, 'cumbia', 'amar azul'),
           (1, 'cumbia', 'alma serrana'), (1, 'cumbia', 'hermanos yaipen'),
           (1, 'cumbia', 'tropicalisimo apache'), (1, 'cumbia', 'los mirlos'), (1, 'cumbia', 'bareto'),
           (1, 'cumbia', 'los palmeras'), (1, 'cumbia', 'damas gratis'), (1, 'cumbia', 'kumbia kings'),
           (1, 'cumbia', 'selena'), (1, 'cumbia', 'marisol'), (1, 'cumbia', 'armonia'), (2, 'salsa', 'salsa'),
           (2, 'salsa', 'marc anthony'), (2, 'salsa', 'celia cruz'), (2, 'salsa', 'willie colon'),
           (2, 'salsa', 'hector lavoe'), (2, 'salsa', 'gran combo'), (2, 'salsa', 'grupo niche'),
           (2, 'salsa', 'victor manuelle'), (2, 'salsa', 'oscar d''leon'), (2, 'salsa', 'ruben blades'),
           (2, 'salsa', 'fania'), (2, 'salsa', 'la india'), (2, 'salsa', 'tito puente'),
           (2, 'salsa', 'eddie palmieri'), (2, 'salsa', 'son cubano'), (2, 'salsa', 'buena vista'),
           (3, 'bachata', 'bachata'), (3, 'bachata', 'romeo santos'), (3, 'bachata', 'aventura'),
           (3, 'bachata', 'prince royce'), (3, 'bachata', 'grupo extra'), (3, 'bachata', 'juan luis guerra'),
           (3, 'bachata', 'merengue'), (3, 'bachata', 'elvis crespo'), (3, 'bachata', 'olga tanon'),
           (3, 'bachata', 'toby love'), (3, 'bachata', 'zacarias ferreira'), (3, 'bachata', 'anthony santos'),
           (4, 'urbano', 'reggaeton'), (4, 'urbano', 'reguet'), (4, 'urbano', 'perreo'),
           (4, 'urbano', 'bad bunny'), (4, 'urbano', 'karol g'), (4, 'urbano', 'daddy yankee'),
           (4, 'urbano', 'feid'), (4, 'urbano', 'j balvin'), (4, 'urbano', 'ozuna'), (4, 'urbano', 'anuel'),
           (4, 'urbano', 'maluma'), (4, 'urbano', 'rauw alejandro'), (4, 'urbano', 'myke towers'),
           (4, 'urbano', 'wisin'), (4, 'urbano', 'yandel'), (4, 'urbano', 'don omar'),
           (4, 'urbano', 'nicky jam'), (4, 'urbano', 'farruko'), (4, 'urbano', 'sech'),
           (4, 'urbano', 'arcangel'), (4, 'urbano', 'de la ghetto'), (4, 'urbano', 'becky g'),
           (4, 'urbano', 'jhay cortez'), (4, 'urbano', 'eladio carrion'), (4, 'urbano', 'tito el bambino'),
           (4, 'urbano', 'zion'), (4, 'urbano', 'lunay'), (4, 'urbano', 'bryant myers'),
           (4, 'urbano', 'nio garcia'), (5, 'hiphop', 'rap'), (5, 'hiphop', 'hip hop'), (5, 'hiphop', 'hip-hop'),
           (5, 'hiphop', 'trap'), (5, 'hiphop', 'drill'), (5, 'hiphop', 'eminem'), (5, 'hiphop', 'kendrick'),
           (5, 'hiphop', 'drake'), (5, 'hiphop', 'travis scott'), (5, 'hiphop', '21 savage'),
           (5, 'hiphop', 'snoop'), (5, 'hiphop', 'tupac'), (5, 'hiphop', '2pac'), (5, 'hiphop', '50 cent'),
           (5, 'hiphop', 'kanye'), (5, 'hiphop', 'j cole'), (5, 'hiphop', 'jay-z'), (5, 'hiphop', 'jay z'),
           (5, 'hiphop', 'post malone'), (5, 'hiphop', 'migos'), (5, 'hiphop', 'cardi b'),
           (5, 'hiphop', 'nicki minaj'), (5, 'hiphop', 'bizarrap'), (5, 'hiphop', 'duki'),
           (5, 'hiphop', 'paulo londra'), (5, 'hiphop', 'trueno'), (5, 'hiphop', 'nicki nicole'),
           (5, 'hiphop', 'cazzu'), (5, 'hiphop', 'khea'), (5, 'hiphop', 'residente'), (5, 'hiphop', 'calle 13'),
           (6, 'rock', 'rock'), (6, 'rock', 'metal'), (6, 'rock', 'punk'), (6, 'rock', 'grunge'),
           (6, 'rock', 'alternativ'), (6, 'rock', 'soda stereo'), (6, 'rock', 'cerati'),
           (6, 'rock', 'metallica'), (6, 'rock', 'queen'), (6, 'rock', 'nirvana'), (6, 'rock', 'ac/dc'),
           (6, 'rock', 'acdc'), (6, 'rock', 'guns n'), (6, 'rock', 'led zeppelin'), (6, 'rock', 'pink floyd'),
           (6, 'rock', 'linkin park'), (6, 'rock', 'green day'), (6, 'rock', 'foo fighters'),
           (6, 'rock', 'heroes del silencio'), (6, 'rock', 'enanitos verdes'), (6, 'rock', 'caifanes'),
           (6, 'rock', 'la renga'), (6, 'rock', 'beatles'), (6, 'rock', 'rolling stones'),
           (6, 'rock', 'red hot'), (6, 'rock', 'radiohead'), (6, 'rock', 'pearl jam'), (6, 'rock', 'bon jovi'),
           (6, 'rock', 'iron maiden'), (6, 'rock', 'megadeth'), (6, 'rock', 'slipknot'),
           (6, 'rock', 'system of a down'), (6, 'rock', 'my chemical'), (6, 'rock', 'oasis'),
           (6, 'rock', 'the killers'), (6, 'rock', 'arctic monkeys'), (6, 'rock', 'sepultura'),
           (6, 'rock', 'mago de oz'), (6, 'rock', 'hombres g'), (6, 'rock', 'los prisioneros'),
           (6, 'rock', 'charly garcia'), (6, 'rock', 'fito paez'), (6, 'rock', 'los fabulosos'),
           (6, 'rock', 'pappo'), (6, 'rock', 'rata blanca'), (6, 'rock', 'la ley'), (6, 'rock', 'mana'),
           (6, 'rock', 'cafe tacvba'), (6, 'rock', 'molotov'), (6, 'rock', 'libido'),
           (6, 'rock', 'mar de copas'), (6, 'rock', 'pedro suarez vertiz'), (6, 'rock', 'kiss'),
           (6, 'rock', 'scorpions'), (6, 'rock', 'black sabbath'), (6, 'rock', 'deep purple'),
           (6, 'rock', 'evanescence'), (6, 'rock', 'paramore'), (6, 'rock', 'avril'), (7, 'pop', 'pop'),
           (7, 'pop', 'taylor swift'), (7, 'pop', 'dua lipa'), (7, 'pop', 'ed sheeran'), (7, 'pop', 'shakira'),
           (7, 'pop', 'ariana grande'), (7, 'pop', 'justin bieber'), (7, 'pop', 'billie eilish'),
           (7, 'pop', 'the weeknd'), (7, 'pop', 'coldplay'), (7, 'pop', 'imagine dragons'),
           (7, 'pop', 'harry styles'), (7, 'pop', 'bruno mars'), (7, 'pop', 'adele'), (7, 'pop', 'katy perry'),
           (7, 'pop', 'maroon 5'), (7, 'pop', 'olivia rodrigo'), (7, 'pop', 'lady gaga'), (7, 'pop', 'rihanna'),
           (7, 'pop', 'beyonce'), (7, 'pop', 'selena gomez'), (7, 'pop', 'miley cyrus'),
           (7, 'pop', 'sabrina carpenter'), (7, 'pop', 'camila cabello'), (7, 'pop', 'shawn mendes'),
           (7, 'pop', 'one direction'), (7, 'pop', 'demi lovato'), (7, 'pop', 'lana del rey'),
           (7, 'pop', 'doja cat'), (7, 'pop', 'sam smith'), (7, 'pop', 'lewis capaldi'), (7, 'pop', 'rosalia'),
           (7, 'pop', 'aitana'), (7, 'pop', 'tini'), (7, 'pop', 'morat'), (7, 'pop', 'sebastian yatra'),
           (7, 'pop', 'camilo'), (7, 'pop', 'reik'), (7, 'pop', 'cnco'), (7, 'pop', 'jesse & joy'),
           (7, 'pop', 'natalia lafourcade'), (7, 'pop', 'pablo alboran'), (7, 'pop', 'david bisbal'),
           (7, 'pop', 'enrique iglesias'), (7, 'pop', 'ricky martin'), (7, 'pop', 'thalia'),
           (7, 'pop', 'paulina rubio'), (7, 'pop', 'belinda'), (7, 'pop', 'rbd'), (8, 'balada', 'balada'),
           (8, 'balada', 'luis miguel'), (8, 'balada', 'ricardo arjona'), (8, 'balada', 'juan gabriel'),
           (8, 'balada', 'franco de vita'), (8, 'balada', 'sin bandera'), (8, 'balada', 'chayanne'),
           (8, 'balada', 'alejandro sanz'), (8, 'balada', 'manzanero'), (8, 'balada', 'jose jose'),
           (8, 'balada', 'jose luis perales'), (8, 'balada', 'camilo sesto'), (8, 'balada', 'ricardo montaner'),
           (8, 'balada', 'marco antonio solis'), (8, 'balada', 'emmanuel'), (8, 'balada', 'cristian castro'),
           (8, 'balada', 'myriam hernandez'), (8, 'balada', 'gloria trevi'), (8, 'balada', 'pimpinela'),
           (8, 'balada', 'roberto carlos'), (8, 'balada', 'julio iglesias'), (8, 'balada', 'bolero'),
           (8, 'balada', 'los panchos'), (9, 'regional', 'corrido'), (9, 'regional', 'banda '),
           (9, 'regional', 'norteno'), (9, 'regional', 'regional mexican'), (9, 'regional', 'peso pluma'),
           (9, 'regional', 'grupo frontera'), (9, 'regional', 'fuerza regida'), (9, 'regional', 'junior h'),
           (9, 'regional', 'natanael cano'), (9, 'regional', 'luis r conriquez'),
           (9, 'regional', 'eslabon armado'), (9, 'regional', 'los tigres'),
           (9, 'regional', 'vicente fernandez'), (9, 'regional', 'ramon ayala'), (9, 'regional', 'intocable'),
           (9, 'regional', 'banda ms'), (9, 'regional', 'calibre 50'), (9, 'regional', 'mariachi'),
           (9, 'regional', 'ranchera'), (9, 'regional', 'alejandro fernandez'), (9, 'regional', 'pedro infante'),
           (9, 'regional', 'christian nodal'), (9, 'regional', 'ariel camacho'), (9, 'regional', 'carin leon'),
           (9, 'regional', 'grupo firme'), (9, 'regional', 'el fantasma'), (10, 'electronica', 'edm'),
           (10, 'electronica', 'electronic'), (10, 'electronica', 'house'), (10, 'electronica', 'techno'),
           (10, 'electronica', 'trance'), (10, 'electronica', 'dubstep'), (10, 'electronica', 'avicii'),
           (10, 'electronica', 'david guetta'), (10, 'electronica', 'calvin harris'),
           (10, 'electronica', 'martin garrix'), (10, 'electronica', 'tiesto'),
           (10, 'electronica', 'marshmello'), (10, 'electronica', 'alan walker'),
           (10, 'electronica', 'skrillex'), (10, 'electronica', 'daft punk'), (10, 'electronica', 'deadmau5'),
           (10, 'electronica', 'kygo'), (10, 'electronica', 'zedd'), (10, 'electronica', 'swedish house'),
           (10, 'electronica', 'the chainsmokers'), (10, 'electronica', 'diplo'),
           (10, 'electronica', 'major lazer'), (10, 'electronica', 'afrojack'), (10, 'electronica', 'hardwell'),
           (10, 'electronica', 'armin van buuren'), (10, 'electronica', 'alok'),
           (10, 'electronica', 'steve aoki'), (11, 'folclore', 'huayno'), (11, 'folclore', 'folclor'),
           (11, 'folclore', 'folklor'), (11, 'folclore', 'andin'), (11, 'folclore', 'vals criollo'),
           (11, 'folclore', 'criolla'), (11, 'folclore', 'marinera'), (11, 'folclore', 'los kjarkas'),
           (11, 'folclore', 'savia andina'), (11, 'folclore', 'dina paucar'), (11, 'folclore', 'sonia morales'),
           (11, 'folclore', 'eva ayllon'), (11, 'folclore', 'chabuca granda'), (11, 'folclore', 'lucha reyes'),
           (11, 'folclore', 'cecilia barraza'), (11, 'folclore', 'los morochucos'),
           (11, 'folclore', 'inti-illimani'), (11, 'folclore', 'violeta parra'),
           (11, 'folclore', 'mercedes sosa'), (11, 'folclore', 'atahualpa yupanqui'),
           (11, 'folclore', 'yma sumac'), (11, 'folclore', 'zampona'), (11, 'folclore', 'charango'),
           (11, 'folclore', 'picaflor de los andes'), (11, 'folclore', 'flor pucarina'), (12, 'clasica', 'jazz'),
           (12, 'clasica', 'classical'), (12, 'clasica', 'clasica'), (12, 'clasica', 'sinfonia'),
           (12, 'clasica', 'symphony'), (12, 'clasica', 'concerto'), (12, 'clasica', 'orchestra'),
           (12, 'clasica', 'sonata'), (12, 'clasica', 'chopin'), (12, 'clasica', 'mozart'),
           (12, 'clasica', 'beethoven'), (12, 'clasica', 'bach'), (12, 'clasica', 'vivaldi'),
           (12, 'clasica', 'debussy'), (12, 'clasica', 'louis armstrong'), (12, 'clasica', 'miles davis'),
           (12, 'clasica', 'frank sinatra'), (12, 'clasica', 'ella fitzgerald'), (12, 'clasica', 'norah jones'),
           (12, 'clasica', 'john coltrane'), (12, 'clasica', 'ludovico einaudi'), (12, 'clasica', 'piano solo'),
           (12, 'clasica', 'lofi'), (12, 'clasica', 'lo-fi'), (12, 'clasica', 'instrumental'),
           (12, 'clasica', 'tchaikovsky'), (12, 'clasica', 'paganini'), (13, 'kpop', 'k-pop'),
           (13, 'kpop', 'kpop'), (13, 'kpop', 'bts'), (13, 'kpop', 'blackpink'), (13, 'kpop', 'twice'),
           (13, 'kpop', 'stray kids'), (13, 'kpop', 'newjeans'), (13, 'kpop', 'exo'), (13, 'kpop', 'seventeen'),
           (13, 'kpop', 'itzy'), (13, 'kpop', '(g)i-dle'), (13, 'kpop', 'aespa'), (13, 'kpop', 'le sserafim'),
           (13, 'kpop', 'red velvet'), (13, 'kpop', 'enhypen'), (13, 'kpop', 'ateez'), (13, 'kpop', 'psy'),
           (13, 'kpop', 'nct'), (13, 'kpop', 'jungkook'), (13, 'kpop', 'jimin'), (13, 'kpop', 'j-pop'),
           (13, 'kpop', 'anime opening'), (13, 'kpop', 'yoasobi'), (14, 'vallenato', 'vallenato'),
           (14, 'vallenato', 'carlos vives'), (14, 'vallenato', 'diomedes'),
           (14, 'vallenato', 'silvestre dangond'), (14, 'vallenato', 'binomio de oro'),
           (14, 'vallenato', 'jorge celedon'), (14, 'vallenato', 'los diablitos'),
           (14, 'vallenato', 'kaleth morales'), (14, 'vallenato', 'fonseca'),
           (14, 'vallenato', 'peter manjarres'), (14, 'vallenato', 'farid ortiz'),
           (14, 'vallenato', 'rafael orozco')
$$;

-- Cómo se le dice a cada género en pantalla (null si no existe).
create or replace function public.juego_genero_nombre(p text)
returns text language sql immutable as $$
    select case p
        when 'cumbia' then 'Cumbia' when 'salsa' then 'Salsa' when 'bachata' then 'Bachata y merengue'
        when 'urbano' then 'Urbano' when 'hiphop' then 'Hip hop' when 'rock' then 'Rock' when 'pop' then 'Pop'
        when 'balada' then 'Baladas' when 'regional' then 'Regional mexicano' when 'electronica' then 'Electrónica'
        when 'folclore' then 'Folclore' when 'clasica' then 'Clásica y jazz' when 'kpop' then 'K-pop'
        when 'vallenato' then 'Vallenato' end;
$$;

create or replace function public.juego_regex(p text)
returns text language sql immutable as $$
    select regexp_replace(p, '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g');
$$;

-- El género de una canción con las mismas reglas que generoDe() de la app: cada palabra que aparece suma
-- (las de 5 letras o menos solo cuentan enteras); vale doble si es larga o está en el artista. Gana el de
-- más puntos y, a igualdad, el que va antes en la lista. Null si no se puede deducir.
create or replace function public.juego_genero_de(d jsonb)
returns text language sql immutable set search_path = public as $$
    with x as (
        select public.juego_plano(concat_ws(' | ',
                   coalesce(nullif(d ->> 'artista', ''), d -> 'artistas' -> 0 ->> 'nombre'), d ->> 'titulo',
                   case when jsonb_typeof(d -> 'album') = 'object' then d -> 'album' ->> 'nombre'
                        when jsonb_typeof(d -> 'album') = 'string' then d ->> 'album' end,
                   d ->> 'subtitulo', d ->> 'genero')) texto,
               public.juego_plano(coalesce(nullif(d ->> 'artista', ''), d -> 'artistas' -> 0 ->> 'nombre', '')) artista
    ), puntos as (
        select g.orden, g.genero,
               sum(case when (length(g.palabra) > 5 and position(g.palabra in x.texto) > 0)
                          or (length(g.palabra) <= 5 and position(btrim(g.palabra) in x.texto) > 0
                              and x.texto ~ ('(^|[^a-z0-9])' || public.juego_regex(btrim(g.palabra)) || '($|[^a-z0-9])'))
                        then case when length(g.palabra) > 5 or position(btrim(g.palabra) in x.artista) > 0 then 2 else 1 end
                        else 0 end) n
          from public.juego_generos_palabras() g cross join x
         group by g.orden, g.genero
    )
    select genero from puntos where n > 0 order by n desc, orden limit 1;
$$;

-- ---------------------------------------------------------------- personas
-- Cómo ve quien llama a otra persona en un ranking público: con nombre si es él mismo, un amigo o un
-- mayor de edad con perfil público; si no, «Un oyente de Caudal».
create or replace function public.juego_persona(p_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
    select case
        when p_id = auth.uid() or public.son_amigos(auth.uid(), p_id)
             or (public.es_mayor(p_id) and coalesce((select perfil_publico from public.perfiles where id = p_id), false))
            then (select jsonb_build_object('id', p.id, 'usuario', p.usuario, 'nombre', p.nombre,
                                            'foto_url', p.foto_url, 'anonimo', false, 'yo', p.id = auth.uid())
                    from public.perfiles p where p.id = p_id)
        else jsonb_build_object('id', null, 'usuario', '', 'nombre', 'Un oyente de Caudal', 'foto_url', null,
                                'anonimo', true, 'yo', false)
    end;
$$;

-- Dentro de un grupo: los miembros se ven con su nombre (como en el chat del grupo).
create or replace function public.juego_persona_grupo(p_id uuid, p_grupo uuid)
returns jsonb language sql stable security definer set search_path = public as $$
    select case
        when exists (select 1 from public.grupo_miembros where grupo = p_grupo and user_id = p_id)
         and exists (select 1 from public.grupo_miembros where grupo = p_grupo and user_id = auth.uid())
            then (select jsonb_build_object('id', p.id, 'usuario', p.usuario, 'nombre', p.nombre,
                                            'foto_url', p.foto_url, 'anonimo', false, 'yo', p.id = auth.uid())
                    from public.perfiles p where p.id = p_id)
        else public.juego_persona(p_id)
    end;
$$;

-- Mis amigos (aceptados y sin bloqueo).
create or replace function public.juego_amigos_de(p_yo uuid)
returns setof uuid language sql stable security definer set search_path = public as $$
    select case when a.de = p_yo then a.para else a.de end
      from public.amistades a
     where a.estado = 'aceptada' and p_yo in (a.de, a.para)
       and not public.bloqueo_entre(a.de, a.para);
$$;

-- ---------------------------------------------------------------- insignias de los juegos
create table if not exists public.juegos_insignias (
    user_id  uuid not null references auth.users (id) on delete cascade,
    clave    text not null check (clave ~ '^[a-z0-9_:-]{1,80}$'),
    juego    text not null check (juego in ('adivina', 'duelos', 'retos')),
    titulo   text not null check (length(titulo) between 1 and 80),
    detalle  text not null default '' check (length(detalle) <= 200),
    ganada   timestamptz not null default now(),
    primary key (user_id, clave)
);
create index if not exists juegos_insignias_ganada on public.juegos_insignias (user_id, ganada desc);
alter table public.juegos_insignias enable row level security;
revoke all on public.juegos_insignias from anon, authenticated;

create or replace function public.juego_dar_insignia(p_user uuid, p_clave text, p_juego text, p_titulo text, p_detalle text)
returns void language sql volatile security definer set search_path = public as $$
    insert into public.juegos_insignias (user_id, clave, juego, titulo, detalle)
    values (p_user, p_clave, p_juego, p_titulo, coalesce(p_detalle, '')) on conflict do nothing;
$$;

-- Semanas ya cerradas (sus insignias repartidas) de cada juego.
create table if not exists public.juegos_semanas_cerradas (
    juego    text not null,
    semana   date not null,
    cerrada  timestamptz not null default now(),
    primary key (juego, semana)
);
alter table public.juegos_semanas_cerradas enable row level security;
revoke all on public.juegos_semanas_cerradas from anon, authenticated;

-- «7 de diciembre» (para los textos de las insignias).
create or replace function public.juego_fecha_texto(p date)
returns text language sql immutable as $$
    select extract(day from p)::int || ' de ' ||
           (array['enero','febrero','marzo','abril','mayo','junio','julio','agosto','septiembre','octubre',
                  'noviembre','diciembre'])[extract(month from p)::int];
$$;

-- ================================================================ 2. Adivina la canción
create table if not exists public.juegos_adivina (
    id         bigint generated always as identity primary key,
    modo       text not null check (modo in ('solo', 'duelo', 'grupo')),
    creador    uuid not null references auth.users (id) on delete cascade,
    rival      uuid references auth.users (id) on delete cascade,
    grupo      uuid references public.grupos (id) on delete cascade,
    fuente     text not null check (fuente in ('popular', 'amigos', 'genero')),
    genero     text check (genero is null or genero ~ '^[a-z]{2,20}$'),
    -- [{cancion: {video_id, titulo, artista, miniatura, duracion}, inicio, opciones: [{titulo, artista}] (4), correcta}]
    preguntas  jsonb not null check (jsonb_typeof(preguntas) = 'array' and jsonb_array_length(preguntas) between 1 and 20),
    creada     timestamptz not null default now(),
    vence      timestamptz not null,
    ganador    uuid,                         -- duelo: quién ganó (null = empate o nadie)
    resuelto   boolean not null default false,
    check ((modo = 'duelo') = (rival is not null)),
    check ((modo = 'grupo') = (grupo is not null))
);
create index if not exists juegos_adivina_creador on public.juegos_adivina (creador, creada desc);
create index if not exists juegos_adivina_rival on public.juegos_adivina (rival, creada desc) where rival is not null;
create index if not exists juegos_adivina_grupo on public.juegos_adivina (grupo, creada desc) where grupo is not null;

create table if not exists public.juegos_adivina_jugadores (
    partida     bigint not null references public.juegos_adivina (id) on delete cascade,
    user_id     uuid not null references auth.users (id) on delete cascade,
    puntos      int not null default 0,
    aciertos    int not null default 0,
    respondidas int not null default 0,
    ms_total    int not null default 0,
    racha       int not null default 0,
    racha_max   int not null default 0,
    rechazado   boolean not null default false,
    unido       timestamptz not null default now(),
    terminado   timestamptz,
    primary key (partida, user_id)
);
create index if not exists juegos_adivina_jugadores_semana on public.juegos_adivina_jugadores (terminado) where terminado is not null;
create index if not exists juegos_adivina_jugadores_usuario on public.juegos_adivina_jugadores (user_id, terminado desc);

create table if not exists public.juegos_adivina_turnos (
    partida     bigint not null references public.juegos_adivina (id) on delete cascade,
    user_id     uuid not null references auth.users (id) on delete cascade,
    n           smallint not null check (n between 1 and 20),
    servida     timestamptz not null default clock_timestamp(),
    mostrada    timestamptz,
    respondida  timestamptz,
    elegida     smallint,
    correcta    boolean,
    ms          int,
    puntos      int not null default 0,
    primary key (partida, user_id, n)
);

alter table public.juegos_adivina           enable row level security;
alter table public.juegos_adivina_jugadores enable row level security;
alter table public.juegos_adivina_turnos    enable row level security;
revoke all on public.juegos_adivina, public.juegos_adivina_jugadores, public.juegos_adivina_turnos from anon, authenticated;

-- Reglas del juego (las mismas que lib/nucleo/juegos_musicales.dart muestra).
create or replace function public.adivina_limite_ms() returns int language sql immutable as $$ select 15000 $$;

-- Puntos de un acierto: 100 por acertar + hasta 100 por rapidez + 10 por cada acierto seguido (máx. 50).
create or replace function public.adivina_puntos(p_ms int, p_racha int)
returns int language sql immutable as $$
    select 100 + round(100.0 * (15000 - least(greatest(coalesce(p_ms, 15000), 0), 15000)) / 15000)::int
               + least(50, 10 * greatest(coalesce(p_racha, 1) - 1, 0));
$$;

-- Las canciones que pueden salir: (video_id, canción limpia, cuántas personas la escuchan).
--   popular: lo que más gente escucha (30 días) o guarda en me gusta (90 días) en Caudal.
--   amigos : lo mismo, pero solo de mis amigos que muestran sus estadísticas (nunca se dice de quién).
--   genero : lo popular que es de ese género (con juego_genero_de).
create or replace function public.adivina_banco(p_fuente text, p_genero text, p_yo uuid)
returns table (vid text, cancion jsonb, gente int) language plpgsql stable security definer set search_path = public as $$
declare
    amigos uuid[];
begin
    if p_fuente = 'amigos' then
        select coalesce(array_agg(f), '{}') into amigos
          from public.juego_amigos_de(p_yo) f
          join public.perfiles p on p.id = f
         where coalesce(p.mostrar_top, true);
    end if;
    return query
    with crudo as (
        select e.user_id, substr(e.clave, 4) v, e.datos
          from public.escuchas e
         where e.clave ~ '^yt:[A-Za-z0-9_-]{11}$' and e.fecha > now() - interval '30 days' and e.fecha <= now() + interval '5 minutes'
           and (p_fuente <> 'amigos' or e.user_id = any (amigos))
        union all
        select m.user_id, substr(m.clave, 4), m.datos
          from public.me_gusta m
         where m.clave ~ '^yt:[A-Za-z0-9_-]{11}$' and m.fecha > now() - interval '90 days'
           and (p_fuente <> 'amigos' or m.user_id = any (amigos))
    ), juntas as (
        select c.v, (array_agg(c.datos order by c.datos ? 'titulo' desc))[1] d, count(distinct c.user_id)::int n
          from crudo c group by c.v
         order by count(distinct c.user_id) desc, c.v
         limit case when p_fuente = 'genero' then 800 else 300 end
    )
    select j.v, public.juego_cancion(j.v, j.d), j.n
      from juntas j
     where nullif(btrim(coalesce(j.d ->> 'titulo', '')), '') is not null
       and (p_fuente <> 'genero' or public.juego_genero_de(j.d) = p_genero);
end $$;

-- Arma las preguntas: 10 canciones distintas (por título y artista) y, para cada una, 3 opciones falsas
-- del mismo banco con otro título. Null si no hay canciones suficientes.
create or replace function public.adivina_armar(p_fuente text, p_genero text, p_yo uuid, p_total int default 10)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    banco jsonb;
    elegidas jsonb;
    salida jsonb := '[]'::jsonb;
    q jsonb;
    falsas jsonb;
    opciones jsonb;
    pos int;
    dur int;
begin
    -- una por título + artista (el mismo tema subido dos veces no cuenta doble)
    select coalesce(jsonb_agg(c), '[]'::jsonb) into banco from (
        select distinct on (public.juego_plano(cancion ->> 'titulo'), public.juego_plano(cancion ->> 'artista')) cancion c
          from public.adivina_banco(p_fuente, p_genero, p_yo)
         order by public.juego_plano(cancion ->> 'titulo'), public.juego_plano(cancion ->> 'artista'), gente desc) x;
    if jsonb_array_length(banco) < greatest(p_total, 4) then return null; end if;
    select jsonb_agg(c) into elegidas from (
        select c from jsonb_array_elements(banco) c order by random() limit p_total) x;
    for q in select value from jsonb_array_elements(elegidas) loop
        select jsonb_agg(jsonb_build_object('titulo', c ->> 'titulo', 'artista', c ->> 'artista')) into falsas from (
            select c from jsonb_array_elements(banco) c
             where public.juego_plano(c ->> 'titulo') <> public.juego_plano(q ->> 'titulo')
             order by random() limit 3) x;
        if falsas is null or jsonb_array_length(falsas) < 3 then return null; end if;
        pos := floor(random() * 4)::int;
        opciones := '[]'::jsonb;
        for i in 0..3 loop
            if i = pos then
                opciones := opciones || jsonb_build_array(jsonb_build_object('titulo', q ->> 'titulo', 'artista', q ->> 'artista'));
            else
                opciones := opciones || jsonb_build_array(falsas -> (case when i < pos then i else i - 1 end));
            end if;
        end loop;
        dur := coalesce((q ->> 'duracion')::int, 0);
        salida := salida || jsonb_build_array(jsonb_build_object(
            'cancion', q,
            -- el fragmento: por la mitad de la canción (nunca el comienzo, que es demasiado fácil)
            'inicio', case when dur >= 60 then least(floor(dur * (0.25 + random() * 0.35))::int, dur - 15) else 0 end,
            'opciones', opciones, 'correcta', pos));
    end loop;
    return salida;
end $$;

-- ¿Puede jugar esta persona esta partida?
create or replace function public.adivina_puede(a public.juegos_adivina, p_yo uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select case a.modo
        when 'solo'  then a.creador = p_yo
        when 'duelo' then p_yo in (a.creador, a.rival) and not public.bloqueo_entre(a.creador, a.rival)
        when 'grupo' then exists (select 1 from public.grupo_miembros where grupo = a.grupo and user_id = p_yo)
        else false end;
$$;

-- Los turnos que se pasaron de tiempo cuentan como fallo (racha a cero).
create or replace function public.adivina_vencer(p_partida bigint, p_yo uuid)
returns void language plpgsql volatile security definer set search_path = public as $$
declare
    t public.juegos_adivina_turnos;
    n_vencidos int := 0;
begin
    for t in select * from public.juegos_adivina_turnos
              where partida = p_partida and user_id = p_yo and respondida is null for update loop
        if clock_timestamp() > least(coalesce(t.mostrada, t.servida + interval '20 seconds'), t.servida + interval '20 seconds')
                               + make_interval(secs => (public.adivina_limite_ms() + 2000) / 1000.0) then
            update public.juegos_adivina_turnos
               set respondida = clock_timestamp(), elegida = null, correcta = false, ms = public.adivina_limite_ms(), puntos = 0
             where partida = t.partida and user_id = t.user_id and n = t.n;
            n_vencidos := n_vencidos + 1;
        end if;
    end loop;
    if n_vencidos > 0 then
        update public.juegos_adivina_jugadores
           set respondidas = respondidas + n_vencidos, racha = 0, ms_total = ms_total + n_vencidos * public.adivina_limite_ms()
         where partida = p_partida and user_id = p_yo;
        perform public.adivina_si_termina(p_partida, p_yo);
    end if;
end $$;

-- Si ya respondió todas: termina, reparte insignias y resuelve el duelo si toca.
create or replace function public.adivina_si_termina(p_partida bigint, p_yo uuid)
returns void language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    j public.juegos_adivina_jugadores;
    total int;
    ganados int;
begin
    select * into a from public.juegos_adivina where id = p_partida;
    total := jsonb_array_length(a.preguntas);
    select * into j from public.juegos_adivina_jugadores where partida = p_partida and user_id = p_yo;
    if j.terminado is not null or j.respondidas < total then return; end if;
    update public.juegos_adivina_jugadores set terminado = now() where partida = p_partida and user_id = p_yo;
    perform public.juego_dar_insignia(p_yo, 'adivina_primera', 'adivina', 'Primera partida', 'Jugaste tu primera partida de Adivina la canción');
    if j.aciertos = total and total >= 10 then
        perform public.juego_dar_insignia(p_yo, 'adivina_perfecta', 'adivina', 'Oído perfecto', 'Acertaste las 10 de una partida');
    end if;
    if j.racha_max >= 5 then
        perform public.juego_dar_insignia(p_yo, 'adivina_racha5', 'adivina', 'En racha', '5 aciertos seguidos');
    end if;
    if a.modo = 'duelo' then
        perform public.adivina_resolver_duelo(p_partida);
        select count(*) into ganados from public.juegos_adivina where modo = 'duelo' and ganador = p_yo;
        if ganados >= 5 then
            perform public.juego_dar_insignia(p_yo, 'adivina_duelos5', 'adivina', 'Invicto', 'Ganaste 5 duelos de Adivina la canción');
        end if;
    end if;
end $$;

-- Un duelo se resuelve cuando terminan los dos, o al vencer (gana quien terminó; si nadie, nadie).
-- Gana quien acierta más; a igualdad, quien tardó menos en total; si también empatan, empate.
create or replace function public.adivina_resolver_duelo(p_partida bigint)
returns void language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    x public.juegos_adivina_jugadores;
    y public.juegos_adivina_jugadores;
    g uuid;
begin
    select * into a from public.juegos_adivina where id = p_partida and modo = 'duelo' for update;
    if not found or a.resuelto then return; end if;
    select * into x from public.juegos_adivina_jugadores where partida = a.id and user_id = a.creador;
    select * into y from public.juegos_adivina_jugadores where partida = a.id and user_id = a.rival;
    if x.terminado is not null and y.terminado is not null then
        g := case when x.aciertos > y.aciertos then a.creador when y.aciertos > x.aciertos then a.rival
                  when x.ms_total < y.ms_total then a.creador when y.ms_total < x.ms_total then a.rival end;
    elsif now() >= a.vence then
        g := case when x.terminado is not null and y.terminado is null then a.creador
                  when y.terminado is not null and x.terminado is null then a.rival end;
    else
        return;
    end if;
    update public.juegos_adivina set ganador = g, resuelto = true where id = a.id;
end $$;

-- Una persona dentro de una partida, como la ve quien llama.
create or replace function public.adivina_persona(a public.juegos_adivina, p_id uuid)
returns jsonb language sql stable security definer set search_path = public as $$
    select case when a.modo = 'grupo' then public.juego_persona_grupo(p_id, a.grupo)
                when a.modo = 'duelo' and p_id in (a.creador, a.rival) and auth.uid() in (a.creador, a.rival)
                    then (select jsonb_build_object('id', p.id, 'usuario', p.usuario, 'nombre', p.nombre,
                                                    'foto_url', p.foto_url, 'anonimo', false, 'yo', p.id = auth.uid())
                            from public.perfiles p where p.id = p_id)
                else public.juego_persona(p_id) end;
$$;

-- La partida como la ve quien llama (sin respuestas de lo que aún no respondió).
create or replace function public.adivina_json(p_partida bigint)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    yo uuid := auth.uid();
    mio public.juegos_adivina_jugadores;
    total int;
    termine boolean;
begin
    select * into a from public.juegos_adivina where id = p_partida;
    if not found then return null; end if;
    if a.modo = 'duelo' and not a.resuelto then perform public.adivina_resolver_duelo(a.id);
        select * into a from public.juegos_adivina where id = p_partida;
    end if;
    total := jsonb_array_length(a.preguntas);
    select * into mio from public.juegos_adivina_jugadores where partida = a.id and user_id = yo;
    termine := mio.terminado is not null;
    return jsonb_build_object(
        'id', a.id, 'modo', a.modo, 'fuente', a.fuente, 'genero', a.genero,
        'genero_nombre', public.juego_genero_nombre(a.genero), 'total', total,
        'creada', (extract(epoch from a.creada) * 1000)::bigint,
        'vence', (extract(epoch from a.vence) * 1000)::bigint,
        'ahora', (extract(epoch from clock_timestamp()) * 1000)::bigint,
        'abierta', now() < a.vence,
        'creador', public.adivina_persona(a, a.creador),
        'rival', case when a.rival is not null then public.adivina_persona(a, a.rival) end,
        'grupo', case when a.grupo is not null then
                     (select jsonb_build_object('id', g.id, 'nombre', g.nombre) from public.grupos g where g.id = a.grupo) end,
        'limite_ms', public.adivina_limite_ms(),
        'yo', case when mio.user_id is not null then jsonb_build_object(
                  'puntos', mio.puntos, 'aciertos', mio.aciertos, 'respondidas', mio.respondidas, 'ms_total', mio.ms_total,
                  'racha_max', mio.racha_max, 'terminado', termine, 'rechazado', mio.rechazado) end,
        -- lo mío, pregunta por pregunta (la canción y la respuesta correcta solo de lo ya respondido)
        'respuestas', coalesce((select jsonb_agg(jsonb_build_object(
                    'n', t.n, 'elegida', t.elegida, 'correcta', t.correcta, 'ms', t.ms, 'puntos', t.puntos,
                    'cancion', a.preguntas -> (t.n - 1) -> 'cancion',
                    'correcta_idx', (a.preguntas -> (t.n - 1) ->> 'correcta')::int) order by t.n)
                  from public.juegos_adivina_turnos t
                 where t.partida = a.id and t.user_id = yo and t.respondida is not null), '[]'::jsonb),
        -- los resultados de los demás: en un duelo, solo después de terminar yo (sin pistas a medias)
        'jugadores', case when a.modo = 'solo' or (a.modo = 'duelo' and not termine and now() < a.vence) then '[]'::jsonb
                     else coalesce((select jsonb_agg(jsonb_build_object(
                              'persona', public.adivina_persona(a, j.user_id), 'puntos', j.puntos, 'aciertos', j.aciertos,
                              'respondidas', j.respondidas, 'ms_total', j.ms_total, 'terminado', j.terminado is not null,
                              'rechazado', j.rechazado, 'yo', j.user_id = yo)
                              order by j.puntos desc, j.aciertos desc, j.ms_total, j.unido)
                         from public.juegos_adivina_jugadores j
                        where j.partida = a.id and (j.user_id = yo or not public.hay_bloqueo(yo, j.user_id))), '[]'::jsonb) end,
        'resuelto', a.resuelto,
        'resultado', case when a.modo <> 'duelo' or not a.resuelto then null
                          when a.ganador is null then 'empate'
                          when a.ganador = yo then 'ganaste' else 'perdiste' end);
end $$;

-- ---------------------------------------------------------------- lo que llama la app
-- Crear una partida. p_modo: solo | duelo (p_rival: id de un amigo) | grupo (p_grupo: un grupo mío).
-- p_fuente: popular | amigos | genero (p_genero: cumbia, rock, pop...).
create or replace function public.adivina_crear(p_modo text, p_fuente text default 'popular', p_genero text default null,
                                                p_rival uuid default null, p_grupo uuid default null)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    preguntas jsonb;
    nueva bigint;
    m text := coalesce(p_modo, 'solo');
    f text := coalesce(p_fuente, 'popular');
    g text := nullif(btrim(lower(coalesce(p_genero, ''))), '');
begin
    if yo is null then raise exception 'Entra con tu cuenta para jugar.'; end if;
    if m not in ('solo', 'duelo', 'grupo') then raise exception 'Ese modo de juego no existe.'; end if;
    if f not in ('popular', 'amigos', 'genero') then raise exception 'Elige de dónde salen las canciones.'; end if;
    if f = 'genero' and public.juego_genero_nombre(g) is null then raise exception 'Elige un género.'; end if;
    if f <> 'genero' then g := null; end if;
    perform pg_advisory_xact_lock(hashtext('adivina-crear'), hashtext(yo::text));
    if (select count(*) from public.juegos_adivina where creador = yo and creada > now() - interval '1 day') >= 40 then
        raise exception 'Ya jugaste muchas partidas hoy. Descansa el oído y vuelve mañana.';
    end if;
    if m = 'duelo' then
        if p_rival is null or p_rival = yo or not public.son_amigos(yo, p_rival) or public.bloqueo_entre(yo, p_rival) then
            raise exception 'Solo puedes retar a tus amigos.';
        end if;
        if (select count(*) from public.juegos_adivina
             where modo = 'duelo' and creador = yo and rival = p_rival and not resuelto and vence > now()) >= 3 then
            raise exception 'Ya tienes 3 duelos sin terminar con esa persona. Espera a que los juegue.';
        end if;
    end if;
    if m = 'grupo' then
        if p_grupo is null or not exists (select 1 from public.grupo_miembros where grupo = p_grupo and user_id = yo) then
            raise exception 'Solo puedes crear partidas en tus grupos.';
        end if;
        if exists (select 1 from public.grupos where id = p_grupo and cerrado) then
            raise exception 'Ese grupo está cerrado.';
        end if;
        if (select count(*) from public.juegos_adivina where grupo = p_grupo and creada > now() - interval '1 day') >= 5 then
            raise exception 'Este grupo ya tiene 5 partidas hoy. Jueguen esas primero.';
        end if;
    end if;
    preguntas := public.adivina_armar(f, g, yo, 10);
    if preguntas is null then
        raise exception '%', case f when 'amigos' then 'Tus amigos todavía no escuchan suficientes canciones. Prueba con «Lo más popular».'
                                    when 'genero' then 'Aún no hay suficientes canciones de ese género. Prueba con otro o con «Lo más popular».'
                                    else 'Aún no hay suficientes canciones en Caudal para una partida. Vuelve en un rato.' end;
    end if;
    insert into public.juegos_adivina (modo, creador, rival, grupo, fuente, genero, preguntas, vence)
    values (m, yo, case when m = 'duelo' then p_rival end, case when m = 'grupo' then p_grupo end, f, g, preguntas,
            now() + case m when 'duelo' then interval '48 hours' when 'grupo' then interval '24 hours' else interval '2 hours' end)
    returning id into nueva;
    insert into public.juegos_adivina_jugadores (partida, user_id) values (nueva, yo);
    return public.adivina_json(nueva);
end $$;

-- La partida (estado, mis respuestas y, al terminar, los resultados).
create or replace function public.adivina_partida(p_partida bigint)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    yo uuid := auth.uid();
begin
    if yo is null then raise exception 'Entra con tu cuenta para jugar.'; end if;
    select * into a from public.juegos_adivina where id = p_partida;
    if not found or not public.adivina_puede(a, yo) then raise exception 'Esa partida ya no está disponible.'; end if;
    perform public.adivina_vencer(a.id, yo);
    return public.adivina_json(a.id);
end $$;

-- La siguiente pregunta: la canción del fragmento y desde qué segundo (las opciones vienen aparte, al
-- empezar a sonar). Si ya respondí todas: {fin: true, partida}.
create or replace function public.adivina_pregunta(p_partida bigint)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    yo uuid := auth.uid();
    j public.juegos_adivina_jugadores;
    n int;
    total int;
    q jsonb;
begin
    if yo is null then raise exception 'Entra con tu cuenta para jugar.'; end if;
    select * into a from public.juegos_adivina where id = p_partida;
    if not found or not public.adivina_puede(a, yo) then raise exception 'Esa partida ya no está disponible.'; end if;
    perform pg_advisory_xact_lock(hashtext('adivina-turno'), hashtext(a.id::text || yo::text));
    total := jsonb_array_length(a.preguntas);
    select * into j from public.juegos_adivina_jugadores where partida = a.id and user_id = yo;
    if j.rechazado then raise exception 'Rechazaste este duelo.'; end if;
    if j.terminado is not null then
        return jsonb_build_object('fin', true, 'partida', public.adivina_json(a.id));
    end if;
    if now() >= a.vence then raise exception 'Esta partida ya terminó.'; end if;
    if j.user_id is null then
        insert into public.juegos_adivina_jugadores (partida, user_id) values (a.id, yo) on conflict do nothing;
    end if;
    perform public.adivina_vencer(a.id, yo);
    select count(*) + 1 into n from public.juegos_adivina_turnos
     where partida = a.id and user_id = yo and respondida is not null;
    if n > total then
        perform public.adivina_si_termina(a.id, yo);
        return jsonb_build_object('fin', true, 'partida', public.adivina_json(a.id));
    end if;
    insert into public.juegos_adivina_turnos (partida, user_id, n) values (a.id, yo, n) on conflict do nothing;
    q := a.preguntas -> (n - 1);
    -- la canción entera va para poder sonarla con el reproductor de siempre; la pantalla no la enseña
    return jsonb_build_object('fin', false, 'n', n, 'total', total, 'pista', q -> 'cancion',
                              'inicio', (q ->> 'inicio')::int, 'fragmento_s', 5, 'limite_ms', public.adivina_limite_ms());
end $$;

-- Las 4 opciones de la pregunta n. Desde aquí empieza a contar el tiempo (con 20 s como mucho de carga
-- desde que se pidió la pregunta).
create or replace function public.adivina_opciones(p_partida bigint, p_n int)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    yo uuid := auth.uid();
    t public.juegos_adivina_turnos;
    desde timestamptz;
begin
    if yo is null then raise exception 'Entra con tu cuenta para jugar.'; end if;
    select * into a from public.juegos_adivina where id = p_partida;
    if not found or not public.adivina_puede(a, yo) then raise exception 'Esa partida ya no está disponible.'; end if;
    select * into t from public.juegos_adivina_turnos where partida = a.id and user_id = yo and n = p_n for update;
    if not found then raise exception 'Primero escucha el fragmento.'; end if;
    if t.respondida is not null then raise exception 'Esa pregunta ya está respondida.'; end if;
    if t.mostrada is null then
        update public.juegos_adivina_turnos set mostrada = clock_timestamp()
         where partida = t.partida and user_id = t.user_id and n = t.n returning * into t;
    end if;
    desde := least(t.mostrada, t.servida + interval '20 seconds');
    return jsonb_build_object('n', t.n, 'opciones', a.preguntas -> (t.n - 1) -> 'opciones',
        'limite_ms', public.adivina_limite_ms(),
        'restante_ms', greatest(0, public.adivina_limite_ms() - (extract(epoch from clock_timestamp() - desde) * 1000)::int));
end $$;

-- Responder la pregunta n con la opción 0..3 (null = «no sé»). La base mide el tiempo y decide.
create or replace function public.adivina_responder(p_partida bigint, p_n int, p_opcion int)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    yo uuid := auth.uid();
    t public.juegos_adivina_turnos;
    j public.juegos_adivina_jugadores;
    q jsonb;
    v_ms int;
    v_ok boolean;
    v_racha int;
    v_pts int := 0;
    total int;
begin
    if yo is null then raise exception 'Entra con tu cuenta para jugar.'; end if;
    select * into a from public.juegos_adivina where id = p_partida;
    if not found or not public.adivina_puede(a, yo) then raise exception 'Esa partida ya no está disponible.'; end if;
    perform pg_advisory_xact_lock(hashtext('adivina-turno'), hashtext(a.id::text || yo::text));
    select * into t from public.juegos_adivina_turnos where partida = a.id and user_id = yo and n = p_n for update;
    if not found then raise exception 'Primero escucha el fragmento.'; end if;
    if t.respondida is not null then raise exception 'Esa pregunta ya está respondida.'; end if;
    if t.mostrada is null then raise exception 'Primero mira las opciones.'; end if;
    if p_opcion is not null and (p_opcion < 0 or p_opcion > 3) then raise exception 'Esa opción no existe.'; end if;
    q := a.preguntas -> (t.n - 1);
    total := jsonb_array_length(a.preguntas);
    v_ms := (extract(epoch from clock_timestamp() - least(t.mostrada, t.servida + interval '20 seconds')) * 1000)::int;
    select * into j from public.juegos_adivina_jugadores where partida = a.id and user_id = yo for update;
    v_ok := v_ms <= public.adivina_limite_ms() + 2000 and p_opcion is not null and p_opcion = (q ->> 'correcta')::int;
    v_ms := least(greatest(v_ms, 0), public.adivina_limite_ms());
    v_racha := case when v_ok then j.racha + 1 else 0 end;
    if v_ok then v_pts := public.adivina_puntos(v_ms, v_racha); end if;
    update public.juegos_adivina_turnos
       set respondida = clock_timestamp(), elegida = p_opcion, correcta = v_ok, ms = v_ms, puntos = v_pts
     where partida = t.partida and user_id = t.user_id and n = t.n;
    update public.juegos_adivina_jugadores
       set puntos = puntos + v_pts, aciertos = aciertos + case when v_ok then 1 else 0 end, respondidas = respondidas + 1,
           ms_total = ms_total + v_ms, racha = v_racha, racha_max = greatest(racha_max, v_racha)
     where partida = a.id and user_id = yo;
    if v_ok and v_ms < 2000 then
        perform public.juego_dar_insignia(yo, 'adivina_rayo', 'adivina', 'Rayo', 'Acertaste una canción en menos de 2 segundos');
    end if;
    perform public.adivina_si_termina(a.id, yo);
    return jsonb_build_object('n', t.n, 'correcta', v_ok, 'correcta_idx', (q ->> 'correcta')::int, 'elegida', p_opcion,
        'ms', v_ms, 'puntos', v_pts, 'racha', v_racha, 'cancion', q -> 'cancion', 'fin', t.n >= total,
        'total_puntos', j.puntos + v_pts);
end $$;

-- El rival rechaza un duelo (queda resuelto sin ganador).
create or replace function public.adivina_rechazar(p_partida bigint)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    a public.juegos_adivina;
    yo uuid := auth.uid();
begin
    if yo is null then raise exception 'Entra con tu cuenta para jugar.'; end if;
    select * into a from public.juegos_adivina where id = p_partida for update;
    if not found or a.modo <> 'duelo' or a.rival <> yo then raise exception 'Ese duelo ya no está disponible.'; end if;
    if exists (select 1 from public.juegos_adivina_turnos where partida = a.id and user_id = yo) then
        raise exception 'Ya empezaste este duelo: termínalo.';
    end if;
    insert into public.juegos_adivina_jugadores (partida, user_id, rechazado) values (a.id, yo, true)
        on conflict (partida, user_id) do update set rechazado = true;
    update public.juegos_adivina set resuelto = true, ganador = null where id = a.id;
    return public.adivina_json(a.id);
end $$;

-- Mis partidas: lo que espera mi turno (duelos que me mandaron, partidas abiertas de mis grupos) y lo
-- último que jugué.
create or replace function public.adivina_mias()
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    vencido bigint;
begin
    if yo is null then raise exception 'Entra con tu cuenta para jugar.'; end if;
    -- los duelos que vencieron se resuelven aquí (gana quien terminó)
    for vencido in select id from public.juegos_adivina
                    where modo = 'duelo' and not resuelto and vence <= now() and yo in (creador, rival) limit 50 loop
        perform public.adivina_resolver_duelo(vencido);
    end loop;
    return jsonb_build_object(
        'pendientes', coalesce((select jsonb_agg(public.adivina_json(pe.id) order by pe.creada desc)
            from (select a.id, a.creada from public.juegos_adivina a
                   where a.vence > now() and public.adivina_puede(a, yo)
                     and ((a.modo = 'duelo' and a.rival = yo and not a.resuelto) or a.modo = 'grupo')
                     and not exists (select 1 from public.juegos_adivina_jugadores j
                                      where j.partida = a.id and j.user_id = yo and (j.terminado is not null or j.rechazado))
                     and not (a.modo = 'grupo' and public.hay_bloqueo(yo, a.creador))
                   order by a.creada desc limit 20) pe), '[]'::jsonb),
        'recientes', coalesce((select jsonb_agg(public.adivina_json(re.partida) order by re.unido desc)
            from (select j.partida, j.unido from public.juegos_adivina_jugadores j
                   where j.user_id = yo and not j.rechazado order by j.unido desc limit 15) re), '[]'::jsonb));
end $$;

-- Cierra las semanas que ya pasaron: el podio global (1.º, 2.º y 3.º) gana su insignia.
create or replace function public.adivina_cerrar_semanas()
returns void language plpgsql volatile security definer set search_path = public as $$
declare
    s date;
    r record;
    hoy date := public.juego_semana_de(now());
begin
    for s in select distinct public.juego_semana_de(j.terminado) from public.juegos_adivina_jugadores j
              where j.terminado is not null and j.terminado < public.juego_inicio(hoy)
                and j.terminado > now() - interval '70 days'
                and not exists (select 1 from public.juegos_semanas_cerradas c
                                 where c.juego = 'adivina' and c.semana = public.juego_semana_de(j.terminado))
              limit 10 loop
        perform pg_advisory_xact_lock(hashtext('adivina-cerrar'), hashtext(s::text));
        insert into public.juegos_semanas_cerradas (juego, semana) values ('adivina', s) on conflict do nothing;
        if not found then continue; end if;
        for r in select * from public.adivina_tabla(s) t where t.puesto <= 3 loop
            perform public.juego_dar_insignia(r.user_id, 'adivina_podio:' || s::text, 'adivina',
                case r.puesto when 1 then 'Campeón de Adivina' when 2 then 'Plata en Adivina' else 'Bronce en Adivina' end,
                r.puesto || '.º puesto de la semana del ' || public.juego_fecha_texto(s));
        end loop;
    end loop;
end $$;

-- La tabla de una semana: cada persona suma sus 10 mejores partidas terminadas esa semana.
create or replace function public.adivina_tabla(p_semana date)
returns table (user_id uuid, puntos bigint, partidas bigint, puesto bigint)
language sql stable security definer set search_path = public as $$
    with p as (
        select j.user_id, j.puntos, row_number() over (partition by j.user_id order by j.puntos desc) n
          from public.juegos_adivina_jugadores j
         where j.terminado >= public.juego_inicio(p_semana) and j.terminado < public.juego_fin(p_semana)
    ), s as (
        select p.user_id, sum(p.puntos) filter (where p.n <= 10) puntos, count(*) partidas,
               max(p.puntos) mejor from p group by p.user_id
    )
    select s.user_id, s.puntos, s.partidas,
           rank() over (order by s.puntos desc, s.mejor desc) puesto
      from s where s.puntos > 0;
$$;

-- Ranking semanal: p_alcance 'amigos' (yo y mis amigos) o 'global' (top 50). Siempre trae mi fila.
create or replace function public.adivina_ranking(p_alcance text default 'global', p_semana date default null)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    s date := coalesce(public.juego_semana_de(public.juego_inicio(p_semana) + interval '1 hour'), public.juego_semana_de(now()));
    amigos boolean := coalesce(p_alcance, 'global') = 'amigos';
begin
    if yo is null then raise exception 'Entra con tu cuenta para ver el ranking.'; end if;
    perform public.adivina_cerrar_semanas();
    return jsonb_build_object(
        'semana', s, 'alcance', case when amigos then 'amigos' else 'global' end,
        'desde', (extract(epoch from public.juego_inicio(s)) * 1000)::bigint,
        'hasta', (extract(epoch from public.juego_fin(s)) * 1000)::bigint,
        'ahora', (extract(epoch from clock_timestamp()) * 1000)::bigint,
        'filas', coalesce((select jsonb_agg(jsonb_build_object(
                     'puesto', x.puesto, 'puntos', x.puntos, 'partidas', x.partidas,
                     'persona', case when amigos then (select jsonb_build_object('id', p.id, 'usuario', p.usuario,
                                         'nombre', p.nombre, 'foto_url', p.foto_url, 'anonimo', false, 'yo', p.id = yo)
                                       from public.perfiles p where p.id = x.user_id)
                                     else public.juego_persona(x.user_id) end) order by x.puesto, x.puntos desc)
              from (select t.*, case when amigos then rank() over (order by t.puntos desc) else t.puesto end puesto2
                      from public.adivina_tabla(s) t
                     where (t.user_id = yo or not public.hay_bloqueo(yo, t.user_id))
                       and (not amigos or t.user_id = yo or t.user_id in (select public.juego_amigos_de(yo)))) y
              cross join lateral (select y.user_id, y.puntos, y.partidas, y.puesto2 puesto) x
             where x.puesto <= 50 or x.user_id = yo), '[]'::jsonb),
        'insignias', coalesce((select jsonb_agg(jsonb_build_object('clave', i.clave, 'titulo', i.titulo, 'detalle', i.detalle,
                                   'ganada', (extract(epoch from i.ganada) * 1000)::bigint) order by i.ganada desc)
                                 from public.juegos_insignias i where i.user_id = yo and i.juego = 'adivina'), '[]'::jsonb));
end $$;

-- ================================================================ 3. Duelos de canciones
create table if not exists public.duelos_semanas (
    semana     date primary key check (extract(isodow from semana) = 1),
    -- [{video_id, titulo, artista, miniatura, duracion}] (8, en el orden del cuadro)
    canciones  jsonb not null check (jsonb_typeof(canciones) = 'array' and jsonb_array_length(canciones) = 8),
    origen     text not null default 'comunidad' check (origen in ('propuestas', 'comunidad', 'mezcla')),
    creado     timestamptz not null default now(),
    campeon    smallint check (campeon between 0 and 7),
    cerrado    timestamptz
);

create table if not exists public.duelos_cruces (
    id         bigint generated always as identity primary key,
    semana     date not null references public.duelos_semanas (semana) on delete cascade,
    ronda      smallint not null check (ronda between 1 and 3),
    pos        smallint not null check (pos between 0 and 3),
    a          smallint not null check (a between 0 and 7),
    b          smallint not null check (b between 0 and 7),
    votos_a    int not null default 0,
    votos_b    int not null default 0,
    ganador    smallint check (ganador between 0 and 7),
    unique (semana, ronda, pos)
);

create table if not exists public.duelos_votos (
    cruce      bigint not null references public.duelos_cruces (id) on delete cascade,
    user_id    uuid not null references auth.users (id) on delete cascade,
    lado       smallint not null check (lado in (0, 1)),
    creado     timestamptz not null default now(),
    primary key (cruce, user_id)
);
create index if not exists duelos_votos_usuario on public.duelos_votos (user_id, creado desc);

create table if not exists public.duelos_propuestas (
    semana     date not null check (extract(isodow from semana) = 1),   -- la semana en que entraría
    user_id    uuid not null references auth.users (id) on delete cascade,
    video_id   text not null check (video_id ~ '^[A-Za-z0-9_-]{11}$'),
    cancion    jsonb not null,
    creado     timestamptz not null default now(),
    primary key (semana, user_id)
);
create index if not exists duelos_propuestas_semana on public.duelos_propuestas (semana, video_id);

alter table public.duelos_semanas    enable row level security;
alter table public.duelos_cruces     enable row level security;
alter table public.duelos_votos      enable row level security;
alter table public.duelos_propuestas enable row level security;
revoke all on public.duelos_semanas, public.duelos_cruces, public.duelos_votos, public.duelos_propuestas from anon, authenticated;

-- Cuándo está abierta cada ronda: cuartos lunes-martes, semifinales miércoles-jueves, final viernes-domingo.
create or replace function public.duelos_desde(p_semana date, p_ronda int)
returns timestamptz language sql stable set search_path = public as $$
    select public.juego_inicio(p_semana) + make_interval(days => (array[0, 2, 4])[p_ronda]);
$$;
create or replace function public.duelos_hasta(p_semana date, p_ronda int)
returns timestamptz language sql stable set search_path = public as $$
    select public.juego_inicio(p_semana) + make_interval(days => (array[2, 4, 7])[p_ronda]);
$$;

-- Arma el torneo de una semana. False si no hay 8 canciones.
create or replace function public.duelos_crear_semana(p_semana date)
returns boolean language plpgsql volatile security definer set search_path = public as $$
declare
    usadas text[];
    elegidas jsonb := '[]'::jsonb;
    vids text[] := '{}';
    r record;
    de_propuestas int := 0;
    ordenadas jsonb;
begin
    if p_semana is null or extract(isodow from p_semana) <> 1 then return false; end if;
    if exists (select 1 from public.duelos_semanas where semana = p_semana) then return true; end if;
    perform pg_advisory_xact_lock(hashtext('duelos-semana'), hashtext(p_semana::text));
    if exists (select 1 from public.duelos_semanas where semana = p_semana) then return true; end if;
    select coalesce(array_agg(distinct x ->> 'video_id'), '{}') into usadas
      from public.duelos_semanas, jsonb_array_elements(canciones) x
     where semana between p_semana - 28 and p_semana - 1;
    -- 1. lo que propuso la comunidad (más propuesta primero; a igualdad, la primera en llegar)
    for r in select p.video_id, (array_agg(p.cancion order by p.creado))[1] c
               from public.duelos_propuestas p
              where p.semana = p_semana and not (p.video_id = any (usadas))
              group by p.video_id
              order by count(*) desc, min(p.creado), p.video_id
              limit 8 loop
        elegidas := elegidas || jsonb_build_array(r.c);
        vids := vids || r.video_id;
        de_propuestas := de_propuestas + 1;
    end loop;
    -- 2. lo más popular de Caudal (orden al azar pero fijo para la semana)
    if cardinality(vids) < 8 then
        for r in select b.vid, b.cancion from (
                     select * from public.adivina_banco('popular', null, null) order by gente desc, vid limit 80) b
                  where not (b.vid = any (usadas)) and not (b.vid = any (vids))
                  order by md5(p_semana::text || b.vid)
                  limit 8 - cardinality(vids) loop
            elegidas := elegidas || jsonb_build_array(r.cancion);
            vids := vids || r.vid;
        end loop;
    end if;
    if cardinality(vids) < 8 then return false; end if;
    -- el cuadro: orden al azar pero fijo (md5), así nadie elige contra quién va
    select jsonb_agg(c order by md5(p_semana::text || (c ->> 'video_id'))) into ordenadas from jsonb_array_elements(elegidas) c;
    insert into public.duelos_semanas (semana, canciones, origen)
    values (p_semana, ordenadas, case when de_propuestas = 8 then 'propuestas' when de_propuestas = 0 then 'comunidad' else 'mezcla' end)
    on conflict (semana) do nothing;
    insert into public.duelos_cruces (semana, ronda, pos, a, b)
    select p_semana, 1, i, i * 2, i * 2 + 1 from generate_series(0, 3) i
    on conflict do nothing;
    return true;
end $$;

-- Resuelve las rondas que ya cerraron (a igualdad de votos pasa la de arriba del cuadro) y abre la
-- siguiente. Al cerrar la final: campeona e insignias.
create or replace function public.duelos_avanzar(p_semana date, p_ahora timestamptz)
returns void language plpgsql volatile security definer set search_path = public as $$
declare
    r int;
    s public.duelos_semanas;
    campeona text;
begin
    select * into s from public.duelos_semanas where semana = p_semana for update;
    if not found or s.cerrado is not null then return; end if;
    for r in 1..3 loop
        exit when p_ahora < public.duelos_hasta(p_semana, r);
        update public.duelos_cruces set ganador = case when votos_b > votos_a then b else a end
         where semana = p_semana and ronda = r and ganador is null;
        if r < 3 then
            insert into public.duelos_cruces (semana, ronda, pos, a, b)
            select p_semana, r + 1, x.pos / 2, min(x.ganador) filter (where x.pos % 2 = 0), min(x.ganador) filter (where x.pos % 2 = 1)
              from public.duelos_cruces x where x.semana = p_semana and x.ronda = r
             group by x.pos / 2
            on conflict do nothing;
        else
            update public.duelos_semanas set campeon = (select ganador from public.duelos_cruces
                                                         where semana = p_semana and ronda = 3 and pos = 0),
                                             cerrado = p_ahora
             where semana = p_semana returning * into s;
            campeona := s.canciones -> s.campeon ->> 'video_id';
            -- «Buen ojo»: quien propuso la campeona
            perform public.juego_dar_insignia(p.user_id, 'duelos_ojo:' || p_semana::text, 'duelos', 'Buen ojo',
                        'Propusiste la canción campeona de la semana del ' || public.juego_fecha_texto(p_semana))
               from public.duelos_propuestas p where p.semana = p_semana and p.video_id = campeona;
            -- «Juez del torneo»: quien votó en los 7 duelos
            perform public.juego_dar_insignia(v.user_id, 'duelos_juez:' || p_semana::text, 'duelos', 'Juez del torneo',
                        'Votaste en los 7 duelos de la semana del ' || public.juego_fecha_texto(p_semana))
               from public.duelos_votos v join public.duelos_cruces c on c.id = v.cruce
              where c.semana = p_semana group by v.user_id having count(*) = 7;
        end if;
    end loop;
end $$;

-- Lo que hace falta cada vez: cerrar lo que pasó y crear la semana actual. Devuelve la semana actual.
create or replace function public.duelos_tic(p_ahora timestamptz default now())
returns date language plpgsql volatile security definer set search_path = public as $$
declare
    hoy date := public.juego_semana_de(p_ahora);
    s date;
begin
    for s in select semana from public.duelos_semanas where cerrado is null and semana <= hoy order by semana limit 10 loop
        perform public.duelos_avanzar(s, p_ahora);
    end loop;
    if public.duelos_crear_semana(hoy) then
        perform public.duelos_avanzar(hoy, p_ahora);
    end if;
    return hoy;
end $$;

-- La semana como la ve quien llama: el cuadro, mis votos y (solo tras votar o al cerrar) los porcentajes.
create or replace function public.duelos_json(p_semana date, p_ahora timestamptz)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    s public.duelos_semanas;
    yo uuid := auth.uid();
    ronda int;
begin
    select * into s from public.duelos_semanas where semana = p_semana;
    ronda := case when p_ahora < public.juego_inicio(p_semana) or p_ahora >= public.juego_fin(p_semana) then null
                  when p_ahora < public.duelos_hasta(p_semana, 1) then 1
                  when p_ahora < public.duelos_hasta(p_semana, 2) then 2 else 3 end;
    if not found then
        return jsonb_build_object('semana', p_semana, 'existe', false,
            'desde', (extract(epoch from public.juego_inicio(p_semana)) * 1000)::bigint,
            'hasta', (extract(epoch from public.juego_fin(p_semana)) * 1000)::bigint,
            'propuesta', (select cancion from public.duelos_propuestas where semana = p_semana + 7 and user_id = yo),
            'propuestas', (select count(*) from public.duelos_propuestas where semana = p_semana + 7));
    end if;
    return jsonb_build_object(
        'semana', s.semana, 'existe', true, 'ronda', ronda, 'cerrado', s.cerrado is not null,
        'desde', (extract(epoch from public.juego_inicio(s.semana)) * 1000)::bigint,
        'hasta', (extract(epoch from public.juego_fin(s.semana)) * 1000)::bigint,
        'ahora', (extract(epoch from p_ahora) * 1000)::bigint,
        'canciones', s.canciones, 'campeon', s.campeon,
        'cruces', coalesce((select jsonb_agg(jsonb_build_object(
                'id', c.id, 'ronda', c.ronda, 'pos', c.pos, 'a', c.a, 'b', c.b, 'ganador', c.ganador,
                'desde', (extract(epoch from public.duelos_desde(c.semana, c.ronda)) * 1000)::bigint,
                'hasta', (extract(epoch from public.duelos_hasta(c.semana, c.ronda)) * 1000)::bigint,
                'abierto', c.ganador is null and p_ahora >= public.duelos_desde(c.semana, c.ronda)
                           and p_ahora < public.duelos_hasta(c.semana, c.ronda),
                'mi_voto', v.lado,
                'votos', case when v.lado is not null or c.ganador is not null then c.votos_a + c.votos_b end,
                'pct_a', case when v.lado is not null or c.ganador is not null then
                              case when c.votos_a + c.votos_b = 0 then 50
                                   else round(100.0 * c.votos_a / (c.votos_a + c.votos_b))::int end end)
              order by c.ronda, c.pos)
            from public.duelos_cruces c
            left join public.duelos_votos v on v.cruce = c.id and v.user_id = yo
           where c.semana = s.semana), '[]'::jsonb),
        'propuesta', (select cancion from public.duelos_propuestas where semana = s.semana + 7 and user_id = yo),
        'propuestas', (select count(*) from public.duelos_propuestas where semana = s.semana + 7));
end $$;

create or replace function public.duelos_actual()
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare hoy date;
begin
    if auth.uid() is null then raise exception 'Entra con tu cuenta para ver los duelos.'; end if;
    hoy := public.duelos_tic(now());
    return public.duelos_json(hoy, now());
end $$;

-- Votar en un duelo abierto: 0 = la canción de arriba, 1 = la de abajo. Un voto por cuenta, sin cambios.
create or replace function public.duelos_votar(p_cruce bigint, p_lado int)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    c public.duelos_cruces;
begin
    if yo is null then raise exception 'Entra con tu cuenta para votar.'; end if;
    if p_lado is null or p_lado not in (0, 1) then raise exception 'Elige una de las dos canciones.'; end if;
    perform public.duelos_tic(now());
    select * into c from public.duelos_cruces where id = p_cruce for update;
    if not found then raise exception 'Ese duelo ya no existe.'; end if;
    if c.ganador is not null or now() < public.duelos_desde(c.semana, c.ronda) or now() >= public.duelos_hasta(c.semana, c.ronda) then
        raise exception 'Este duelo no está abierto para votar.';
    end if;
    insert into public.duelos_votos (cruce, user_id, lado) values (c.id, yo, p_lado) on conflict do nothing;
    if not found then raise exception 'Ya votaste en este duelo.'; end if;
    update public.duelos_cruces
       set votos_a = votos_a + case when p_lado = 0 then 1 else 0 end, votos_b = votos_b + case when p_lado = 1 then 1 else 0 end
     where id = c.id;
    return public.duelos_json(c.semana, now());
end $$;

-- Proponer una canción para el torneo de la semana que viene (una por cuenta; proponer otra la cambia).
create or replace function public.duelos_proponer(p_cancion jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    vid text := coalesce(p_cancion ->> 'video_id', case when p_cancion ->> 'clave' like 'yt:%' then substr(p_cancion ->> 'clave', 4) end);
    hoy date;
begin
    if yo is null then raise exception 'Entra con tu cuenta para proponer una canción.'; end if;
    if p_cancion is null or jsonb_typeof(p_cancion) <> 'object' or coalesce(vid, '') !~ '^[A-Za-z0-9_-]{11}$' then
        raise exception 'Elige una canción del buscador de Caudal.';
    end if;
    if nullif(btrim(coalesce(p_cancion ->> 'titulo', '')), '') is null then raise exception 'Esa canción no tiene título.'; end if;
    hoy := public.duelos_tic(now());
    insert into public.duelos_propuestas (semana, user_id, video_id, cancion)
    values (hoy + 7, yo, vid, public.juego_cancion(vid, p_cancion))
    on conflict (semana, user_id) do update set video_id = excluded.video_id, cancion = excluded.cancion, creado = now();
    return public.duelos_json(hoy, now());
end $$;

-- Las últimas semanas con su campeona.
create or replace function public.duelos_semanas_pasadas(p_cuantas int default 8)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
begin
    if auth.uid() is null then raise exception 'Entra con tu cuenta para ver los duelos.'; end if;
    perform public.duelos_tic(now());
    return coalesce((select jsonb_agg(jsonb_build_object('semana', s.semana, 'cerrado', s.cerrado is not null,
                         'campeona', case when s.campeon is not null then s.canciones -> s.campeon::int end) order by s.semana desc)
                       from (select * from public.duelos_semanas where cerrado is not null order by semana desc
                              limit greatest(1, least(coalesce(p_cuantas, 8), 52))) s), '[]'::jsonb);
end $$;

-- ================================================================ 4. Retos de escucha semanales
-- (clave, grupo, título, detalle, meta). Cada semana salen 2 del grupo «escuchar» y 2 de «comunidad».
create or replace function public.retos_escucha_catalogo()
returns table (clave text, grupo text, titulo text, detalle text, meta int) language sql immutable as $$
    values ('generos',         'escuchar',  'Explorador de géneros', 'Escucha 5 géneros distintos', 5),
           ('artistas_nuevos', 'escuchar',  'Descubre artistas',     'Escucha 3 artistas que nunca habías escuchado', 3),
           ('disco',           'escuchar',  'Un disco a fondo',      'Escucha 5 canciones distintas de un mismo disco', 5),
           ('dias',            'escuchar',  'Música cada día',       'Escucha música 5 días distintos', 5),
           ('canciones',       'escuchar',  'Maratón',               'Escucha 40 canciones distintas', 40),
           ('compartir',       'comunidad', 'Comparte el amor',      'Manda una canción a un amigo por el chat', 1),
           ('me_gusta',        'comunidad', 'Nuevos favoritos',      'Dale me gusta a 5 canciones', 5),
           ('adivina',         'comunidad', 'Oído fino',             'Termina 3 partidas de Adivina la canción', 3),
           ('duelos',          'comunidad', 'Juez de duelos',        'Vota en 3 duelos de canciones', 3)
$$;

-- Los retos de una semana (siempre los mismos para todos; orden al azar pero fijo).
create or replace function public.retos_escucha_de_semana(p_semana date)
returns text[] language sql immutable set search_path = public as $$
    select array(select clave from (
        (select clave, grupo from public.retos_escucha_catalogo() where grupo = 'escuchar'
          order by md5(p_semana::text || clave) limit 2)
        union all
        (select clave, grupo from public.retos_escucha_catalogo() where grupo = 'comunidad'
          order by md5(p_semana::text || clave) limit 2)) x order by grupo desc, clave);
$$;

create table if not exists public.retos_escucha_hechos (
    user_id  uuid not null references auth.users (id) on delete cascade,
    semana   date not null,
    clave    text not null,
    hecho    timestamptz not null default now(),
    primary key (user_id, semana, clave)
);
alter table public.retos_escucha_hechos enable row level security;
revoke all on public.retos_escucha_hechos from anon, authenticated;

-- El progreso de un reto, contado AQUÍ con lo que la base ya tiene de esa persona esa semana.
-- (Las escuchas llegan con la sincronización de la app: lo de las últimas horas puede tardar un poco.)
create or replace function public.retos_escucha_valor(p_yo uuid, p_clave text, p_semana date, p_ahora timestamptz)
returns int language plpgsql stable security definer set search_path = public as $$
declare
    desde timestamptz := public.juego_inicio(p_semana);
    hasta timestamptz := least(public.juego_fin(p_semana), p_ahora + interval '5 minutes');
    v int := 0;
begin
    case p_clave
    when 'generos' then
        select count(distinct g) into v from (
            select public.juego_genero_de((array_agg(e.datos))[1]) g
              from public.escuchas e where e.user_id = p_yo and e.fecha >= desde and e.fecha < hasta
             group by e.clave limit 400) x where g is not null;
    when 'artistas_nuevos' then
        select count(*) into v from (
            select distinct public.juego_plano(coalesce(nullif(e.datos -> 'artistas' -> 0 ->> 'nombre', ''), e.datos ->> 'artista')) a
              from public.escuchas e where e.user_id = p_yo and e.fecha >= desde and e.fecha < hasta) x
         where coalesce(x.a, '') <> ''
           and not exists (select 1 from public.escuchas o
                            where o.user_id = p_yo and o.fecha < desde
                              and public.juego_plano(coalesce(nullif(o.datos -> 'artistas' -> 0 ->> 'nombre', ''), o.datos ->> 'artista')) = x.a);
    when 'disco' then
        select coalesce(max(n), 0) into v from (
            select count(distinct e.clave) n from public.escuchas e
             where e.user_id = p_yo and e.fecha >= desde and e.fecha < hasta and jsonb_typeof(e.datos -> 'album') = 'object'
               and coalesce(nullif(e.datos -> 'album' ->> 'id', ''), nullif(public.juego_plano(e.datos -> 'album' ->> 'nombre'), '')) is not null
             group by coalesce(nullif(e.datos -> 'album' ->> 'id', ''), public.juego_plano(e.datos -> 'album' ->> 'nombre'))) x;
    when 'dias' then
        select count(distinct (e.fecha at time zone 'America/Lima')::date) into v
          from public.escuchas e where e.user_id = p_yo and e.fecha >= desde and e.fecha < hasta;
    when 'canciones' then
        select count(distinct e.clave) into v from public.escuchas e where e.user_id = p_yo and e.fecha >= desde and e.fecha < hasta;
    when 'compartir' then
        -- una canción mandada en un chat con alguien que es mi amigo
        select count(*) into v from public.mensajes m join public.chats c on c.id = m.chat
         where m.autor = p_yo and m.pista is not null and m.creado >= desde and m.creado < hasta
           and exists (select 1 from public.amistades a where a.estado = 'aceptada'
                        and ((a.de = c.a and a.para = c.b) or (a.de = c.b and a.para = c.a)));
    when 'me_gusta' then
        select count(*) into v from public.me_gusta m where m.user_id = p_yo and m.fecha >= desde and m.fecha < hasta;
    when 'adivina' then
        select count(*) into v from public.juegos_adivina_jugadores j
         where j.user_id = p_yo and j.terminado >= desde and j.terminado < hasta;
    when 'duelos' then
        select count(*) into v from public.duelos_votos d where d.user_id = p_yo and d.creado >= desde and d.creado < hasta;
    else v := 0;
    end case;
    return coalesce(v, 0);
end $$;

-- Mira (y apunta) los retos de una semana; si están todos, la insignia «Semana completa».
create or replace function public.retos_escucha_revisar(p_yo uuid, p_semana date, p_ahora timestamptz)
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    c record;
    v int;
    salida jsonb := '[]'::jsonb;
    hechos int := 0;
    total int := 0;
    h timestamptz;
begin
    for c in select k.* from public.retos_escucha_catalogo() k
              where k.clave = any (public.retos_escucha_de_semana(p_semana))
              order by array_position(public.retos_escucha_de_semana(p_semana), k.clave) loop
        total := total + 1;
        select hecho into h from public.retos_escucha_hechos where user_id = p_yo and semana = p_semana and clave = c.clave;
        v := public.retos_escucha_valor(p_yo, c.clave, p_semana, p_ahora);
        -- se apunta mientras dura la semana y hasta 2 días después (por si las escuchas llegaron tarde)
        if h is null and v >= c.meta and p_ahora < public.juego_fin(p_semana) + interval '2 days' then
            insert into public.retos_escucha_hechos (user_id, semana, clave) values (p_yo, p_semana, c.clave)
                on conflict do nothing returning hecho into h;
        end if;
        if h is not null then hechos := hechos + 1; v := greatest(v, c.meta); end if;
        salida := salida || jsonb_build_array(jsonb_build_object(
            'clave', c.clave, 'grupo', c.grupo, 'titulo', c.titulo, 'detalle', c.detalle, 'meta', c.meta,
            'valor', least(v, c.meta), 'hecho', h is not null,
            'hecho_en', case when h is not null then (extract(epoch from h) * 1000)::bigint end));
    end loop;
    if total > 0 and hechos = total then
        perform public.juego_dar_insignia(p_yo, 'retos_semana:' || p_semana::text, 'retos', 'Semana completa',
            'Completaste los retos de escucha de la semana del ' || public.juego_fecha_texto(p_semana));
    end if;
    return jsonb_build_object('semana', p_semana, 'retos', salida, 'hechos', hechos, 'total', total,
        'completa', total > 0 and hechos = total);
end $$;

-- Lo que llama la app: los retos de esta semana con su progreso (y de paso apunta lo que quedó
-- completo la semana pasada si las escuchas llegaron tarde).
create or replace function public.retos_escucha_semana()
returns jsonb language plpgsql volatile security definer set search_path = public as $$
declare
    yo uuid := auth.uid();
    hoy date := public.juego_semana_de(now());
    r jsonb;
begin
    if yo is null then raise exception 'Entra con tu cuenta para ver tus retos.'; end if;
    perform pg_advisory_xact_lock(hashtext('retos-escucha'), hashtext(yo::text));
    perform public.retos_escucha_revisar(yo, hoy - 7, now());
    r := public.retos_escucha_revisar(yo, hoy, now());
    return r || jsonb_build_object(
        'desde', (extract(epoch from public.juego_inicio(hoy)) * 1000)::bigint,
        'hasta', (extract(epoch from public.juego_fin(hoy)) * 1000)::bigint,
        'ahora', (extract(epoch from clock_timestamp()) * 1000)::bigint,
        'semanas_completas', (select count(*) from public.juegos_insignias where user_id = yo and clave like 'retos_semana:%'));
end $$;

-- ================================================================ 5. comunes para la app
-- Mis insignias de los tres juegos (la más nueva primero).
create or replace function public.juegos_mis_insignias()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
    if auth.uid() is null then raise exception 'Entra con tu cuenta.'; end if;
    return coalesce((select jsonb_agg(jsonb_build_object('clave', i.clave, 'juego', i.juego, 'titulo', i.titulo,
                              'detalle', i.detalle, 'ganada', (extract(epoch from i.ganada) * 1000)::bigint) order by i.ganada desc)
                       from public.juegos_insignias i where i.user_id = auth.uid()), '[]'::jsonb);
end $$;

-- Las insignias de otra persona (mismas reglas que su vitrina de logros: amigos, o perfil público de
-- mayor de edad; nunca con bloqueo).
create or replace function public.juegos_insignias_de(p_usuario text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    p public.perfiles;
    yo uuid := auth.uid();
begin
    if yo is null then return null; end if;
    select * into p from public.perfiles where usuario = lower(btrim(replace(coalesce(p_usuario, ''), '@', '')));
    if p.id is null or public.hay_bloqueo(yo, p.id) then return null; end if;
    if not (p.id = yo or public.son_amigos(yo, p.id) or (p.perfil_publico and public.es_mayor(p.id))) then return null; end if;
    return coalesce((select jsonb_agg(jsonb_build_object('clave', i.clave, 'juego', i.juego, 'titulo', i.titulo,
                              'detalle', i.detalle, 'ganada', (extract(epoch from i.ganada) * 1000)::bigint) order by i.ganada desc)
                       from public.juegos_insignias i where i.user_id = p.id), '[]'::jsonb);
end $$;

-- Para un globo o un aviso: cuántas cosas esperan mi turno.
create or replace function public.juegos_pendientes()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare yo uuid := auth.uid();
begin
    if yo is null then return null; end if;
    return jsonb_build_object(
        'duelos', (select count(*) from public.juegos_adivina a
                    where a.modo = 'duelo' and a.rival = yo and a.vence > now() and not a.resuelto
                      and not public.bloqueo_entre(a.creador, a.rival)
                      and not exists (select 1 from public.juegos_adivina_jugadores j
                                       where j.partida = a.id and j.user_id = yo and (j.terminado is not null or j.rechazado))),
        'grupos', (select count(*) from public.juegos_adivina a
                    where a.modo = 'grupo' and a.vence > now()
                      and exists (select 1 from public.grupo_miembros m where m.grupo = a.grupo and m.user_id = yo)
                      and not public.bloqueo_entre(a.creador, yo)
                      and not exists (select 1 from public.juegos_adivina_jugadores j
                                       where j.partida = a.id and j.user_id = yo and j.terminado is not null)),
        'votar', (select count(*) from public.duelos_cruces c
                   where c.ganador is null and now() >= public.duelos_desde(c.semana, c.ronda)
                     and now() < public.duelos_hasta(c.semana, c.ronda)
                     and not exists (select 1 from public.duelos_votos v where v.cruce = c.id and v.user_id = yo)));
end $$;

-- ---------------------------------------------------------------- tarea semanal (si hay pg_cron)
do $$
begin
    if exists (select 1 from pg_extension where extname = 'pg_cron') then
        begin
            execute $c$select cron.schedule('caudal-duelos', '7 5 * * *', 'select public.duelos_tic(now())')$c$;
        exception when others then
            raise notice 'No se pudo programar la tarea de los duelos (se hace igual al abrirlos): %', sqlerrm;
        end;
    end if;
end $$;

-- ---------------------------------------------------------------- permisos
do $$
declare f text;
begin
    -- lo que llama la app (con sesión)
    foreach f in array array[
        'adivina_crear(text, text, text, uuid, uuid)', 'adivina_partida(bigint)', 'adivina_pregunta(bigint)',
        'adivina_opciones(bigint, int)', 'adivina_responder(bigint, int, int)', 'adivina_rechazar(bigint)',
        'adivina_mias()', 'adivina_ranking(text, date)',
        'duelos_actual()', 'duelos_votar(bigint, int)', 'duelos_proponer(jsonb)', 'duelos_semanas_pasadas(int)',
        'retos_escucha_semana()', 'juegos_mis_insignias()', 'juegos_insignias_de(text)', 'juegos_pendientes()']
    loop
        execute format('revoke all on function public.%s from public, anon', f);
        execute format('grant execute on function public.%s to authenticated', f);
    end loop;
    -- ayudas internas: nadie las llama desde la app
    foreach f in array array[
        'juego_semana_de(timestamptz)', 'juego_inicio(date)', 'juego_fin(date)', 'juego_plano(text)',
        'juego_cancion(text, jsonb)', 'juego_generos_palabras()', 'juego_genero_nombre(text)', 'juego_regex(text)',
        'juego_genero_de(jsonb)', 'juego_persona(uuid)', 'juego_persona_grupo(uuid, uuid)', 'juego_amigos_de(uuid)',
        'juego_dar_insignia(uuid, text, text, text, text)', 'juego_fecha_texto(date)',
        'adivina_limite_ms()', 'adivina_puntos(int, int)', 'adivina_banco(text, text, uuid)',
        'adivina_armar(text, text, uuid, int)', 'adivina_puede(public.juegos_adivina, uuid)', 'adivina_vencer(bigint, uuid)',
        'adivina_si_termina(bigint, uuid)', 'adivina_resolver_duelo(bigint)',
        'adivina_persona(public.juegos_adivina, uuid)', 'adivina_json(bigint)', 'adivina_cerrar_semanas()',
        'adivina_tabla(date)',
        'duelos_desde(date, int)', 'duelos_hasta(date, int)', 'duelos_crear_semana(date)',
        'duelos_avanzar(date, timestamptz)', 'duelos_tic(timestamptz)', 'duelos_json(date, timestamptz)',
        'retos_escucha_catalogo()', 'retos_escucha_de_semana(date)', 'retos_escucha_valor(uuid, text, date, timestamptz)',
        'retos_escucha_revisar(uuid, date, timestamptz)']
    loop
        execute format('revoke all on function public.%s from public, anon, authenticated', f);
    end loop;
end $$;
