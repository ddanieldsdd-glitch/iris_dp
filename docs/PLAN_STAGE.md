# Plan ST · IRIS Stage como estudio: espacio, luz y planos (2026-11-26)

## Contexto

Daniel quiere que IRIS Stage sea la herramienta principal de previsualización, a la altura de Unreal, Blender, KaveLight o Cine Tracer. El flujo ideal:
1. Espacio: escaneo, fotos/vídeo de la localización, recetas o dibujo, en 2D y 3D a la vez. Modelado y texturas.
2. Luz: sobre ese espacio, en 2D y 3D.
3. Planos: ver plano a plano en el 3D de forma rápida. Mover la cámara dentro del visor del plano mueve la cámara de la planta.

Todo debe llegar a Unreal, pero sin Unreal IRIS Stage tiene que valer por sí solo: luz, textura de la imagen, lente, etc.

**Lo que hay hoy** (revisado el 2026-11-26):
- **Pantalla IRIS Stage** (`lib/features/iris_stage/iris_stage_screen.dart`, 697 líneas): lista de sets → 3D, guía de 6 pasos de Unreal, tarjeta «Abrir en Unreal», biblioteca, Render RTX, y todo el flujo antiguo por archivos (JSON para Unreal/LUKA, escala del lienzo, reimportar renders, 5 pasos). El acceso del hub aún dice «Unreal en vivo · render RTX · exportar a UE5 y LUKA».
- **Repetido:** Render RTX en 3 sitios, biblioteca de Unreal en 3 sitios y dos guías de Unreal solapadas.
- **2D y 3D:** `PlanWorkspaceScreen` → `CameraPlanEditor` (5.829 líneas). El 3D va en un panel lateral o a pantalla completa (`Plan3dScreen`, `rig/plan_3d_view.dart`, 3.122 líneas). El visor es three.js (`assets/viewer3d/viewer.js`, 2.784 líneas).
- **Planos en 3D:** existe una tira de planos (`rig/plan_3d_shots.dart`) y «ver por la cámara» (`viewFromCamera`). Pero cambiar a otro plano cierra y vuelve a abrir el 3D, el encuadre es siempre 16:9 y **no hay sincronía**: mover la vista por la cámara no mueve la cámara de la planta.
- **Luz:** se edita sobre todo en el panel 2D (`PlanLightControls`, fotómetro, luz por plano). En 3D hay un panel corto de foco, modo luz real o claro, niebla `FogExp2` y conos.
- **Lo que no tiene el visor:** IES, tone mapping, profundidad de campo, haz volumétrico. Además ignora `rollDeg`, `focusM` y `sensorMm`.
- **Escaneo:**
  - RealityScan desde vídeo, captura guiada con ARKit, muros desde la malla y revisión de piezas.
  - De la foto solo se saca el **color medio**: no se proyecta su textura.

## Estado (2026-11-26, rama `plan/stage-estudio`)

**Tanda 1 hecha (sin publicar):**
- **ST.0 · Pantalla inicial nueva** (`iris_stage_screen.dart`):
  - el camino 1 Espacio → 2 Luz → 3 Planos;
  - «Nuevo espacio» con cuatro entradas (`iris_stage_new_space.dart`): Escanear, Desde fotos o vídeo, Lugar tipo y Dibujar;
  - una tarjeta por set con su planta en miniatura, piezas, luces y planos, y un botón por entorno (`iris_stage_sets.dart`);
  - Unreal en una sola tarjeta, con la guía plegada;
  - el flujo por archivos en «Avanzado» (`iris_stage_files.dart`);
  - el hub ya no dice «LUKA».
- **ST.1 · Estudio con pestañas Espacio · Luz · Planos** sobre el 3D a pantalla entera (`StageWorkspace`, `StageWorkspaceTabs`):
  - teclas 1, 2 y 3;
  - cada entorno filtra «Añadir» (`Plan3dEditing.only`), elige maqueta o luz real y ordena el lateral;
  - Luz estrena la mesa de luces (`StageLightDesk`): encendido, nivel y color por foco.
- **ST.4 · Plano a plano y cámara en la mano:**
  - pasar de plano desde el 3D ya no lo cierra: la planta nueva se engancha al 3D abierto (`Plan3dStageLink`);
  - ← y → pasan de plano;
  - mirando por una cámara:
    - arrastrar mira (cabeza de trípode), W A S D Q E y la rueda la mueven, y en el iPad dos dedos desplazan y pellizcar avanza;
    - al soltar, el visor manda `camPose` y la cámara de la planta se mueve, gira, sube e inclina (`PlanScene3d.applyCamPose`), con deshacer;
    - si la planta mueve la cámara, el visor la sigue.
  - Encuadre con la relación de aspecto del sensor (y el anamórfico) en el visor y en las fotos para el storyboard, con el roll y sin ver la propia cámara.

**Tanda 2 hecha (sin publicar):**
- **Cómo se revela la imagen con luz real** (ST.3, ST.5):
  - «Fotómetro» (lineal, como hasta ahora), **AgX** o **ACES**;
  - la curva pone el gris medio de IRIS (0,104 = 1/(1,2·2^EV)) en su sitio.
- **Falso color de exposición** en el 3D, por pasos respecto al gris medio, con la leyenda en el visor: negro, −5, −2,5, gris 18 %, +1 piel, +2,3 y quemado.
- **Profundidad de campo** al mirar por una cámara (ST.4):
  - círculo de confusión con su focal, su T, la distancia de foco y el ancho del sensor;
  - se puede apagar en el lateral.
  - Va en un paso de imagen propio del visor (render a textura con profundidad), sin librerías nuevas.

**Tanda 3 hecha (sin publicar):**
- **Textura desde la foto** (ST.2), `arch/photo_texture.dart` y `photo_texture_sheet.dart`:
  - se selecciona una pared, un forjado o un volumen en el 3D y se pulsa «Textura desde la foto»;
  - se elige una foto de la localización y se llevan sus cuatro esquinas a las de la pared o el suelo en la foto;
  - IRIS la endereza (homografía, muestreo bilineal, en un isolate) y la guarda en `projects/<id>/textures/`;
  - la pieza la lleva en `props['photoTex']` con su color medio lineal;
  - el visor la pinta de borde a borde: a lo largo de la pared y de su pie a lo alto, o sobre el contorno del forjado;
  - va en el glTF como material `IRIS_foto_…`;
  - se puede cambiar o quitar.
- **Fotos para el storyboard** con la profundidad de campo, el roll y el formato del sensor de la cámara.

**Tanda 4 hecha (sin publicar):**
- **La luz de cada plano en el 3D del set** (ST.3):
  - en la tira, los planos con luz propia llevan una bombilla;
  - al mirar por uno (tocándolo o con ← y →), el visor enseña sus focos tal como los tiene: los que no usa, apagados y en su sitio;
  - al salir de la cámara, vuelve la luz del set;
  - mientras tanto, los focos ajustados en el plano no se mueven desde el 3D del set (se cambian en su planta) y la mesa de luces lo avisa, con «Luz del set» para volver.
- **Haz en el aire:**
  - los conos se ven más cerca del foco y por el centro, y se apagan hacia la punta y los bordes;
  - con humo aparecen aunque los conos estén quitados;
  - con luz real, brillan según las candelas del foco para la exposición de la cámara.
- El falso color en la planta 2D ya existía (mapa de exposición).

**Tanda 5 hecha (sin publicar):**
- **Modelar en el 3D** (ST.2), `rig/plan_3d_vertices.dart`:
  - al seleccionar una pared, un forjado o un volumen en Espacio, sus puntas salen como asas naranjas, del mismo tamaño en pantalla y por encima de todo;
  - se arrastran sobre su cota y, al soltar, se pegan a la punta más cercana (a menos de 20 cm) o a la rejilla de 5 cm;
  - una pared arrastra con ella las que se unen en esa punta;
  - en forjados y volúmenes, las asas blancas del centro de cada lado añaden un vértice, y Alt y toque en una punta lo quita (siempre quedan tres);
  - cada cambio se guarda en la planta con deshacer.

**Tanda 6 hecha (sin publicar):**
- **Dibujar a mano en el 3D** (ST.2), sección «Modelar» de Espacio:
  - se elige Paredes, Suelo o Volumen y se tocan las esquinas en el suelo;
  - el contorno se ve mientras se dibuja;
  - tocar la primera esquina cierra; Intro, doble toque o «Terminar» acaban, y Esc o «Cancelar» lo dejan;
  - los puntos se pegan a las puntas que ya hay y a la rejilla de 5 cm;
  - salen paredes (una por tramo, cerradas si se vuelve a la primera), un forjado o un volumen nuevos en la planta.

**Tanda 7 hecha (sin publicar):**
- **Huecos** (ST.2):
  - puertas, puertas dobles, ventanas y huecos en «Añadir» › Huecos del 3D, que se enganchan a la pared más cercana a donde se sueltan;
  - «Hueco» en Modelar dibuja un hueco dentro del suelo o volumen que lo contiene (escalera, patio).
- **Calco** (ST.2), `rig/camera_calco.dart`:
  - por la cámara, «Calco: una foto encima» pone una foto de la localización en transparencia dentro del marco;
  - la transparencia se regula, y la foto se guarda en la cámara y en `textures/` del proyecto;
  - sirve para mover la cámara hasta que encaje y modelar encima.
- **IES en el 3D** (ST.3):
  - el archivo IES de un foco guarda su caída cada 2,5° (`iesCurve`);
  - el visor la proyecta como imagen del foco, con su apertura y su borde reales.
- **Grabar un movimiento** (ST.4), `rig/camera_move.dart`:
  - por la cámara, «Grabar movimiento» guarda la toma (15 poses por segundo, hasta dos minutos) y «Ver la toma» la repite;
  - la cámara vuelve a donde empezó y la toma se resume en marcas del plano: una cada medio metro o cada 20° de giro, más la del final.
- **Vista partida 2D | 3D** (ST.1), `rig/stage_plan_pane.dart`:
  - un botón en la barra del estudio pone la planta al lado del 3D (o encima, en pantallas estrechas);
  - tocar en la planta selecciona también en el 3D, y al revés.
- **Foto de calidad** (ST.5), sin librerías nuevas:
  - las fotos para el storyboard son ahora la media de 16 pasadas, cada una con la imagen movida menos de un píxel y la fuente de cada foco con sombra movida dentro de su tamaño;
  - salen bordes limpios y sombras con penumbra, en algo más de medio segundo en el Mac.
- **Limpieza** (ST.7):
  - la guía de Unreal ya solo está en Ayuda;
  - la ayuda no repite la tarjeta de Unreal.

**Lo que queda:**
- ST.6 (Unreal al completo, en el PC de Daniel): más adelante, por decisión suya (2026-11-26).
  - Incluye mandar la foto de las texturas, el calco, el IES y las tomas grabadas en el paquete `.irisstage`.
  - El widget de pasos de Unreal (`unreal_stage_steps.dart`) se queda para entonces.
- Ideas que no son del plan:
  - usar el color medio de la foto para el rebote de la luz;
  - un trazador de rayos de verdad, solo con el sí de Daniel tras decirle cuál, de dónde y cuánto pesa.

## Propuesta

**Una sola pantalla de estudio** con tres entornos de trabajo en pestañas arriba, como los «workspaces» de Blender: **Espacio · Luz · Planos**. Cada entorno usa el mismo visor y la misma planta. Cambia lo que se ve, las herramientas y los paneles. Las piezas del estudio:
- **Visor central:**
  - 3D, 2D o los dos partidos, con la selección compartida.
  - Cubo de vistas, WASD con el botón derecho y órbita.
- **Izquierda:** las herramientas del entorno, como «Place Actors» de Unreal o la barra de Blender.
- **Derecha:** «En la escena» (como el World Outliner, filtrado por clase) y «Detalles» (transformar, material, luz, cámara).
- **Abajo:** la biblioteca de contenido (lugares tipo, piezas, materiales, muebles y assets de Unreal) en Espacio, y la tira de planos y el tiempo en Planos y en Luz.

Se construye **reorganizando `CameraPlanEditor` y `Plan3dView`**, no rehaciéndolos. Ya tienen paleta, panel lateral, lista de elementos (`_showOutliner`), 3D lateral, `Plan3dEditing` y la tira de planos. Hay que:
- añadir un `StageWorkspace` (espacio, luz, planos) que elige herramientas, paneles y modo del visor;
- sacar los paneles a archivos aparte, porque el editor ya pasa de 5.800 líneas.

### ST.0 · Pantalla inicial de IRIS Stage, visual e intuitiva
- Arriba, el flujo en tres pasos con iconos grandes: **1 Espacio → 2 Luz → 3 Planos**.
- **Tarjetas de cada set con una miniatura 3D** (`cameraStill` o vista iso guardada al cerrar el 3D), agrupadas por localización.
  - Cada tarjeta lleva su estado: escaneado, con espacio, con luz, y N planos con cámara.
  - Botones directos: «Espacio», «Luz», «Plano a plano».
- **«Nuevo espacio»** con cuatro entradas visuales: Escanear (iPhone), Desde fotos o vídeo (RealityScan), Lugar tipo (recetas AM.8) y Dibujar.
- **Unreal en una sola tarjeta compacta**: estado de la conexión, «Abrir en Unreal», biblioteca y Render RTX. La guía pasa a «Ayuda».
- **Lo obsoleto sale de la pantalla:**
  - el flujo por archivos (exportar JSON para Unreal/LUKA, escala del lienzo, reimportar renders, los 5 pasos) se **esconde en un menú «Avanzado»**, no se borra (decisión de Daniel, 2026-11-26);
  - los botones repetidos de RTX y de biblioteca;
  - el texto «LUKA» del hub;
  - la tarjeta de Unreal duplicada dentro del tutorial.

### ST.1 · El estudio: armazón y entornos
- `StageWorkspace` en el editor. Pestañas Espacio · Luz · Planos en la barra superior; atajos 1, 2 y 3.
- Visor 3D, 2D o partido (2D | 3D) en una pantalla, con la selección y el nivel activo compartidos.
- «En la escena» y «Detalles» a la derecha. La biblioteca abajo, plegable.
- **En iPad:** paneles en hojas deslizables y el visor a toda pantalla. **En iPhone:** solo ver, cámara y planos.

### ST.2 · Entorno Espacio: crear, modelar y texturizar
- Herramientas a la izquierda: Escanear, Desde fotos, Lugar tipo, Muro, Forjado/Volumen, Escalera, Barrido, Terreno, Abertura, Muebles.
- **Modelado en el 3D:**
  - mover, girar y empujar/tirar (ya en parte);
  - mover las puntas de un muro y los vértices de un forjado o volumen;
  - imán a otras piezas y a la rejilla;
  - dibujar un polígono punto a punto;
  - dibujar huecos.
- **Texturas:**
  - selector de material con miniaturas (existe) y pintar material por cara en el 3D;
  - **«Textura desde la foto»:** proyectar la foto real de la localización sobre una pared o un suelo, con su perspectiva corregida a cuatro esquinas, como material propio del set. La textura viaja a Unreal.
- **De la localización real al espacio:**
  - fotos y vídeo → RealityScan → revisión de piezas (existe) → piezas paramétricas con la textura proyectada;
  - **calco:** una foto de referencia puesta en el 3D sobre su pared, para modelar encima.
- Optimizar para la planta: la malla del escaneo pasa a ser piel opcional, y las piezas del motor son las que mandan (decisión ES).

### ST.3 · Entorno Luz
- **Izquierda:** catálogo de focos (el de la lista de material) con miniatura y búsqueda.
- **Derecha:** lista de luces con encendido, nivel y color en una fila, como una mesa de luces. Faders de intensidad, CCT/RGB y gelatina, y grupos.
- **Visor:**
  - luz real con la exposición de la cámara (ISO, obturador, T-stop, ND), ya calculada en IRIS;
  - **tone mapping** (AgX o ACES) y falso color de exposición en 3D y en 2D (`plan_light_map.dart`), con fotómetros puestos;
  - conos, y haz volumétrico con la niebla;
  - perfiles IES de los focos que los tengan;
  - modificadores visibles (softbox, rejilla, chimera).
- **Luz por plano:** la luz de cada plano (`PlanLightUse`) en la tira de abajo; al cambiar de plano, se enciende su luz.
- **«Ver la luz en la cara»:** el fotómetro a la altura de los ojos del personaje (doble de luz, F6.6.5).

### ST.4 · Entorno Planos: plano a plano y la cámara en la mano
- **Tira de planos siempre visible** (escena → planos con miniatura).
  - Tocar uno pone su vista al instante, sin cerrar ni recargar el 3D si es el mismo set; los de otro set cargan en su sitio.
  - ← y → pasan de plano.
- **Cámara pilotada (lo pedido):**
  - dentro del visor del plano, WASD/ratón (o un dedo para mirar y dos para moverse en iPad) mueven la **cámara del plano**;
  - el visor manda su pose (`camPose`: posición, altura, rumbo, inclinación y giro) y la app actualiza el elemento cámara en la planta (posición, `rotation`, `CameraAim` altura e inclinación, `camRoll`), con deshacer;
  - lo que se mueve en la planta se ve en el visor.
- **Lente:**
  - focal (anillo) y formato del sensor (`sensorMm`, alto y squeeze) con el encuadre de su relación de aspecto, no siempre 16:9;
  - líneas de encuadre, roll;
  - profundidad de campo con `focusM` y el T-stop.
- **Fotos del plano al storyboard** (existe) y comparar con la foto de referencia del plano en transparencia.
- **Grabar un movimiento:** el recorrido de la cámara pilotada se guarda como marcas y tiempos del plano (una versión sencilla de F6.7).

### ST.5 · Imagen sin Unreal
- Exposición física coherente con IRIS (lux ↔ ev100), tone mapping, bloom suave, SSAO y sombras suaves, profundidad de campo, haz volumétrico.
- Un «still de calidad» más lento para el storyboard, refinado por pasadas.
  - Daniel acepta añadir una librería abierta de render al visor (por ejemplo, un trazador de rayos para three.js).
  - Antes de descargarla se le dice cuál es, de dónde viene y cuánto pesa, y se espera su sí.

### ST.6 · Unreal al completo
- Cada entorno tiene su espejo en Unreal:
  - piezas, materiales y texturas proyectadas;
  - focos con intensidad, color, IES y gelatinas;
  - cámara con todos sus parámetros (F6.22.4) y plano a plano con un CineCameraActor por plano.
- Lo prueba Daniel en su PC. Si no hay Unreal, todo vale con IRIS Stage.

### ST.7 · Limpieza
- Quitar lo obsoleto de ST.0 y lo que deje de usarse en el 3D lateral. Revisar los textos del hub y la ayuda.

## Decisiones de Daniel (2026-11-26)
- Un estudio con pestañas Espacio · Luz · Planos, no pantallas separadas.
- El flujo antiguo de Unreal por archivos va a «Avanzado».
- Se empieza por el inicio, el estudio y el plano a plano con la cámara pilotada.
- Se puede añadir una librería de render, avisando antes de descargarla.
- Se trabaja en el worktree `iris_dp_autoria` en una rama nueva `plan/stage-estudio`, que sale de `plan/motor-arquitectonico`. No se cambia de rama en carpetas compartidas.

## Orden (por tandas, cada una probada y publicable)
1. ST.0 y ST.1: pantalla inicial nueva y armazón con pestañas.
2. ST.4: plano a plano instantáneo y cámara pilotada con sincronía.
3. ST.3: entorno Luz, con tone mapping, falso color y faders.
4. ST.2: modelado en 3D y textura desde la foto.
5. ST.5: imagen sin Unreal.
6. ST.6: Unreal al completo, en el PC.
7. ST.7: limpieza.

## Archivos principales
- Inicio: `lib/features/iris_stage/iris_stage_screen.dart` (reescrita), `iris_stage_sets.dart`, `lib/features/project_hub/project_hub_destinations.dart`.
- Estudio: `camera_plan_editor.dart` (+ `_panel`, `_toolbar`, `_gestures`), `plan_workspace_screen.dart`, nuevo `lib/features/iris_stage/studio/` (pestañas, «En la escena», «Detalles», biblioteca).
- 3D: `rig/plan_3d_view.dart`, `rig/plan_3d_shots.dart`, `rig/plan_scene3d.dart`, `assets/viewer3d/viewer.js` (`viewFromCamera`, `camPose`, tone mapping, DOF, IES, volumétrico).
- Cámara: `camera_aim.dart`, `camera_shot_sync.dart`.
- Luz: `plan_light_controls.dart`, `plan_light_map.dart`, `plan_meter_panel.dart`, `light/`.
- Escaneo y textura: `rig/scan_engine.dart`, `rig/scan_review.dart`, `arch/arch_material.dart` (material propio con textura de foto).
- Unreal: `tools/unreal/iris_stage/Content/Python/iris_stage_link.py`, `lib/features/unreal_link/`.
- Plan: `docs/PLAN_STAGE.md` (nuevo) y referencias en `PLAN_F6_3D_PREVIS.md` y `PLAN_MAESTRO.md`.

## Comprobación
- **En cada tanda:**
  - pruebas de widget del estudio (pestañas, paneles y atajos);
  - pruebas de modelo (`camPose` → elemento cámara, con deshacer; plano a plano sin recargar);
  - `flutter test` completo, `flutter analyze` sin avisos nuevos, `check_architecture`.
- **Visor:** en el navegador (`window.iris`), como hasta ahora: capturas del visor por la cámara antes y después de mover, encuadre por formato y tone mapping.
- **App:** en el Mac con una copia de la base en solo lectura. Capturas de la pantalla inicial y de cada entorno, enviadas a Daniel.
- **Unreal:** un `.irisstage` de prueba por tanda para el PC de Daniel.
- **Sin publicar** hasta su visto bueno, por paquetes.
