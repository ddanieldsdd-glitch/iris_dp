# Plan UI · El estudio de IRIS Stage como Unreal y Blender (2026-11-26)

## Contexto

Daniel quiere rediseñar las pantallas de trabajo 2D y 3D para que las funciones nuevas (modelado, calco, grabar movimiento, luz por plano, IES…) se usen mejor. El modelo son Unreal Engine, Blender y KaveLight:
- paneles que se cambian de tamaño;
- un panel de Detalles con posición, giro, escala y medidas numéricas;
- un gizmo para mover, girar y escalar, en 2D y en 3D.

**Respuestas de Daniel (2026-11-26):**
- **IRIS Stage es la base:** del 3D y del 2D (planta de luz y cámara).
- **Dos modos en IRIS Stage:** Arquitectura, y Cámara y luz.
- **Vistas en pestañas y pantalla partida:** el layout del 3D y el del 2D se eligen y conviven en pantalla partida, con varias pestañas que muestran apartados distintos, como en Unreal.
- **Planos:** cada plano conserva su nombre con número y escena, y su imagen.
- **Prioridad:** primero los paneles y Detalles; después el gizmo, la barra del visor y la biblioteca.
- **iPad:** en horizontal, los mismos paneles plegables a una barra de iconos; en vertical, hojas.

**Lo que hay hoy** (mapa del código):
- `CameraPlanEditor` (`camera_plan_editor.dart`, build en :4677) es quien tiene los elementos, el deshacer (`_commitHistory` :2821) y el guardado. Se monta como un `Row` de piezas de ancho fijo:
  - la paleta, de 196 de ancho;
  - el lienzo;
  - el outliner, de 300;
  - el 3D lateral, de 640, con el único divisor que se arrastra (:5650);
  - los Detalles (`_ElementPanel`), de 240.
- **El 3D a pantalla completa** (`Plan3dScreen`, `rig/plan_3d_view.dart:3624`):
  - recibe los elementos y los callbacks del editor;
  - tiene la barra lateral fija de 300 y el outliner de 280;
  - la vista partida es fija.
- **Transformar:** `PlanTransform` y `PlanTransformFields` (`rig/plan_transform*.dart`) dan X, Y, giro, altura y cota, sin medidas. Las medidas están repartidas en deslizadores de `plan_piece_controls.dart`:
  - `ArchSolid.resize`;
  - el grosor y el alto de `PlanSegment`;
  - `LightScene.widthKey` y `depthKey`;
  - `PropBox`, tarimas, pilares…
- **Gizmo:**
  - 2D: solo el asa de giro (`_drawRotationHandle`, painter :3489).
  - 3D (`viewer.js` `addGizmo` :918): mover, girar, subir y apuntar. No escala ni tiene imán.
- **Atajos que chocan:** en 2D, W es la herramienta muro y R gira; en el visor, WASD/QE mueven la cámara.

## Propuesta

**IRIS Stage se convierte en la entrada única a la planta.** Abrir un set desde IRIS Stage, o desde la planta de luz y cámara, abre el mismo estudio, que es `CameraPlanEditor` reorganizado, sin rehacerlo. El editor ya es dueño de los elementos, de la selección, del deshacer y del guardado, y ya monta el 3D dentro (`Plan3dView`). Lo que cambia es cómo se colocan las piezas.

```
┌ Arquitectura | Cámara y luz ─────────── barra: herramientas · deshacer · guardar ┐
│ Herramientas │ [Planta 2D][3D][Por la cámara A] ┃ [3D] │ En la escena          │
│  (Place)     │  barra del visor: Persp · Luz real · Mostrar · imán 5cm 15° ×0.1 │
│              │                                  ┃      │──────────────────────│
│              │          visor 2D                ┃  3D  │ Detalles              │
│              │                                  ┃      │ Posición  X Y Cota    │
│              │                                  ┃      │ Giro      °           │
│              │                                  ┃      │ Medidas   An Fo Al    │
├──────────────┴──────────────────────────────────┸──────┴──────────────────────┤
│ Abajo: Biblioteca (Arquitectura) · Planos 12A Esc.3 [imagen] (Cámara y luz)    │
└────────────────────────────────────────────────────────────────────────────────┘
```

### UI.1 · El dock: paneles que se ajustan y vistas en pestañas
- Un `StageDock` propio, sin librerías nuevas: un árbol de divisiones horizontales y verticales, con grupos de pestañas en las hojas.
  - Los divisores se arrastran con el cursor de redimensionar, igual que el divisor actual del 3D.
  - Las pestañas se arrastran a otro grupo o al borde para partir la pantalla; menú «Partir a la derecha / abajo».
- **Pestañas de visor:**
  - Planta 2D (el lienzo actual);
  - 3D (`Plan3dView` embebido);
  - Por la cámara (un 3D bloqueado en un plano);
  - en el futuro, Alzado.
- **Paneles laterales y de abajo** (plegables y redimensionables):
  - **Herramientas** (`PlanPalette`), a la izquierda;
  - **En la escena** (`PlanOutliner`) y **Detalles**, a la derecha;
  - **Biblioteca** y **Planos**, abajo.
- **El layout se guarda por modo**, en prefs locales, y no viaja a la nube. Lleva «Restablecer layout». Hay layouts de partida:
  - Arquitectura: 2D | 3D;
  - Cámara y luz: 3D | Por la cámara.
- **Archivos:** nuevo `lib/features/iris_stage/studio/` con:
  - `stage_dock.dart` (el modelo del árbol, JSON) y `stage_dock_view.dart`;
  - `stage_panels.dart`;
  - `stage_layouts.dart`.
- **Cambio en el editor:** el `Row` de :5113 pasa a `StageDock`. Los ±600 líneas de paneles salen a archivos `part` o a widgets aparte, para no engordar el editor.

### UI.2 · Dos modos: Arquitectura, y Cámara y luz
- `StageWorkspace` pasa de tres entornos a dos: `architecture` y `cameraLight`. Lo que era «Planos» entra en Cámara y luz, con la tira abajo. Atajos 1 y 2.
- Cada modo elige:
  - las herramientas de la izquierda (las secciones `offers(group)` que ya hay);
  - las secciones de Detalles;
  - el panel de abajo;
  - el layout guardado.
- **Lo que se ve en cada modo:**
  - Arquitectura muestra paredes, suelos, volúmenes y muebles. Las luces y las cámaras salen atenuadas y no se seleccionan.
  - Cámara y luz deja la arquitectura fija para no moverla sin querer. Se puede soltar con un candado.
- **Entrada única:**
  - Desde IRIS Stage, cada set tiene «Arquitectura» y «Cámara y luz».
  - La planta de luz y cámara (`PlanWorkspaceScreen`) abre este mismo estudio en Cámara y luz.
  - `Plan3dScreen` a pantalla completa queda como el estudio con una sola pestaña 3D, para quien venga de un enlace viejo.

### UI.3 · Detalles como Unreal: posición, giro, escala y medidas
- **Un nuevo `PlanDimensions`** (`rig/plan_dimensions.dart`): por tipo de pieza, sus medidas en metros y cómo se aplican. Reúne las que hoy están sueltas:
  - volumen y forjado: `ArchSolid.sizeM`/`resize`, `heightM`, `thickM`;
  - pared: largo (mueve el final), grosor y alto;
  - mueble y caja: `LightScene` ancho, fondo y alto;
  - árbol y roca: `sizeKey`;
  - huecos, escalera, barrido, truss, pilar y tela;
  - foco: el tamaño del panel o la fuente.
- **Escala uniforme** (×) junto a las medidas, con candado de proporción, como el de Unreal.
- **Panel `StageDetails`**, en secciones plegables como en Unreal:
  - **Transformar:** X, Y, Cota (Z), Giro, Escala y Medidas. Campos numéricos con arrastre horizontal sobre la etiqueta para cambiar el valor (scrub) y escritura directa, con unidades m/cm.
  - **Material, Luz, Cámara y Plano:** los controles que ya existen (`plan_piece_controls`, `PlanLightControls`, la lente y el calco) se reutilizan dentro de cada sección.
  - Varias piezas seleccionadas: los campos comunes, con «—» si difieren.
- **Deshacer:** todo pasa por `PlanTransform` y `PlanDimensions` con un solo `_commitHistory` al soltar.

### UI.4 · Gizmo mover, girar y escalar, en 2D y en 3D
- **Modos de gizmo** con Q (seleccionar), W (mover), E (girar) y R (escalar), como en Unreal. Para no romper lo que hay:
  - el muro pasa a Mayús+W;
  - girar 15° pasa a `[` y `]`;
  - en el visor, WASD/QE solo mueven la cámara con el botón derecho pulsado, como ya hace Unreal.
- **3D** (`viewer.js`): `addGizmo` según el modo:
  - mover: flechas X, Y y Z, más el plano;
  - girar: el anillo que ya hay;
  - escalar: cubos en los ejes y asas en las esquinas de la caja.
- **Mensaje nuevo:** `scale {id, sx, sy, sz}`, que se aplica con `PlanDimensions`.
- **2D** (painter y gestures): asas en las esquinas y los lados de la caja de la pieza para cambiar las medidas, más el asa de giro de siempre. Mayús mantiene la proporción.
- **Imán** con valores elegibles en la barra del visor, como en Unreal: posición 1, 5, 10 o 50 cm; giro 5°, 15° o 45°; escala 0,1. Vale para el 2D y el 3D. El imán a puntas (`Plan3dVertices.snapTo`) sigue igual.

### UI.5 · La barra del visor y la biblioteca de abajo
- **Barra del visor** en cada pestaña:
  - vista: Perspectiva, Planta, Alzados, Por la cámara;
  - iluminación: Luz real, Claro o Falso color;
  - Mostrar: capas, conos, rejilla y etiquetas;
  - imán;
  - velocidad de cámara.
- **Biblioteca de abajo** (Content Browser), con pestañas y búsqueda, y miniaturas:
  - Lugares tipo (`ArchRecipe`);
  - Piezas (`Plan3dEditing.items`, `PropBox.presets`);
  - Materiales (`ArchMaterial.all`);
  - Focos (`PlanLightBrowser`, catálogo);
  - Unreal (`UnrealLibraryScreen`).
  - Se arrastra al visor 2D o al 3D para colocar.

### UI.6 · Cámara y luz al estilo KaveLight
- **Abajo, la tira de planos.** Cada plano lleva:
  - número y escena (por ejemplo «12A · Esc. 3»);
  - su imagen (still o storyboard, como ahora);
  - su bombilla si tiene luz propia.

  Tocar un plano lo pone en la pestaña «Por la cámara».
- **Mesa de luces** como panel acoplable: una fila por foco con encendido, fader, CCT/color y grupo. Al tocar una fila se selecciona el foco en los visores.
- Sigue todo lo hecho en ST:
  - grabar y reproducir;
  - el calco;
  - el still de calidad;
  - la luz por plano.

## Orden (tandas probadas, sin publicar hasta su visto bueno)
1. **UI.1 + UI.2:** el dock con divisores y pestañas, layouts por modo, los dos modos y la entrada única desde IRIS Stage y desde la planta.
2. **UI.3:** `PlanDimensions` y Detalles numérico (posición, giro, escala y medidas).
3. **UI.4:** el gizmo W/E/R en el 3D y las asas en el 2D, con el imán.
4. **UI.5:** la barra del visor y la biblioteca de abajo.
5. **UI.6:** la tira de planos y la mesa de luces. Después, limpieza de lo que deje de usarse (la barra fija del 3D y el outliner de 280).

## Archivos principales
- Nuevos:
  - `lib/features/iris_stage/studio/` (dock, layouts, paneles, Detalles, biblioteca, barra del visor);
  - `lib/features/camera_plan/rig/plan_dimensions.dart`.
- Cambian:
  - `camera_plan_editor.dart` (el body pasa a `StageDock`) y `camera_plan_editor_keys.dart` (Q/W/E/R);
  - `camera_plan_editor_gestures.dart` y `camera_plan_painter.dart` (asas de medida);
  - `rig/plan_3d_view.dart` (embebido sin barra propia, `Plan3dScreen` como envoltorio) y `rig/stage_workspace.dart` (dos modos);
  - `rig/plan_transform_fields.dart` (a campos con scrub);
  - `assets/viewer3d/viewer.js` (gizmo por modo, escala, imán, teclas con el botón derecho);
  - `lib/features/iris_stage/iris_stage_sets.dart` y `plan_workspace_screen.dart` (entrada única).
- Se reutilizan:
  - `PlanPalette`, `PlanOutliner`, `PlanLightBrowser`;
  - `plan_piece_controls.dart`, `PlanLightControls`;
  - `Plan3dShotStrip`, `PlanThumbnail`, `ArchMaterial` y `ArchRecipe`.

## Comprobación
- **Pruebas de modelo:**
  - `StageDock`: partir, mover pestaña, cerrar, JSON de ida y vuelta, mínimo de tamaño;
  - `PlanDimensions` por tipo de pieza, con deshacer;
  - la escala con proporción;
  - el imán.
- **Pruebas de widget:**
  - los divisores se arrastran;
  - el cambio de modo;
  - los campos de Detalles con scrub y escritos;
  - Q, W, E y R.
- **Visor en el navegador** (la copia en el scratchpad, `window.iris`): el gizmo por modo, el mensaje `scale` y el imán.
- `flutter test` completo, `flutter analyze` (sin pasar de 154) y `check_architecture`.
- **App en el Mac:** con bundle `.prueba`, la nube apagada y una copia de la base. Capturas del estudio en los dos modos y con la pantalla partida, enviadas a Daniel.
- **Sin commit ni publicación** hasta que Daniel lo pida, por paquetes. Rama `plan/stage-estudio`, en el worktree `iris_dp_autoria`.

## Estado (2026-11-26, rama `plan/stage-estudio`, sin commit)

Hecho:
- **UI.1, el dock:** está en `lib/features/iris_stage/studio/` (`stage_dock.dart`, `stage_dock_view.dart`, `stage_layouts.dart`).
  - Pestañas y divisores que se arrastran; partir a un borde; cerrar y abrir pestañas.
  - Un layout por modo, guardado en este aparato, con «Restablecer».
  - El editor (`camera_plan_editor_studio.dart`) lo usa con ancho ≥ 1100. Con menos ancho, todo sigue como antes.
- **UI.2, los dos modos:** `StageWorkspace.architecture` y `cameraLight`, con el candado de la arquitectura en Cámara y luz.
  - En los visores se coge lo que el modo deja.
  - IRIS Stage abre el estudio en el modo pedido, sin el 3D a pantalla entera.
- **UI.3:** `rig/plan_dimensions.dart` reúne las medidas de cada pieza. Detalles enseña posición, giro, escala y medidas.
  - Se arrastra el nombre de un campo para cambiar su valor.
  - Lleva el candado de proporción.
- **UI.4, el gizmo:**
  - Q, W, E y R en el visor 3D: flechas por ejes, aro y cubos de escalar, con el mensaje `scale`.
  - Imán elegible en la barra del visor (`rig/plan_3d_gizmo_bar.dart`).
  - En la planta: asas de medida con R (`rig/plan_resize.dart`). La pared pasa a Mayús+W y girar de 15 en 15, a `[` y `]`.
- **UI.5 y UI.6, en parte:**
  - La biblioteca abajo (`stage_library.dart`): tocar o arrastrar una pieza a la planta.
  - La mesa de luces como pestaña en Cámara y luz.
  - La tira de planos (número, escena e imagen) sigue arriba del 3D.

Pendiente:
- En el iPad, los paneles plegados a una barra de iconos.
- La barra del visor con vista y Mostrar.
- Arrastrar de la biblioteca al 3D.
- La pestaña «Por la cámara».
- La tira de planos como panel aparte.
- Probarlo a mano en el Mac.

## UI.7 · Arreglos tras la primera prueba (2026-11-27)
- Menú Archivo · Editar · Ventana · Ayuda; Ventana abre y cierra cada panel y lo devuelve a su sitio.
- Cada cosa en un sitio: Herramientas según el modo (Arquitectura sin luces ni reparto; Cámara y luz sin sala), la Biblioteca solo con huecos y atrezzo, y el 3D del estudio sin su «Añadir». Se puede soltar de la Biblioteca en el 3D.
- Cámara y luz abre con Planta | 3D encima de «Por la cámara», y Planos abajo; la Biblioteca, solo si se abre desde Ventana. Layouts guardados v2.
- Gizmo como Unreal en el centro de la pieza, en 2D (`PlanGizmo2d`) y 3D: W flechas X/Y/Z y plano, E aro, R ejes con cubos; lo que cambia junto al cursor.
- Pendiente: aros de inclinación de focos y cámaras en el 3D, barra de iconos del iPad.

## UI.8 · Un solo estudio en todos los anchos, iPad primero (2026-11-30)

Tras repasar las dos pantallas con Daniel: iPad primero, reordenar a fondo sin rehacer y bocetos antes de programar (artifact «Bocetos UI.8»).

Hecho (rama `plan/stage-estudio`, sin publicar):
- **Un estudio para todos los anchos.**
  - Mac y Windows con 1100 o más: el dock.
  - iPad y ventanas estrechas: raíl de iconos (`studio/stage_rail.dart`), con paneles que flotan o se fijan, y Detalles a la derecha solo con algo seleccionado.
  - En vertical y en el iPhone: el raíl abajo y los paneles como hoja.
  - Planta | 3D | Por la cámara con un divisor de 24 pt.
  - `camera_plan_editor_touch.dart`.
- **Gestos en la planta:** un dedo dibuja o arrastra; con dos, pellizco para el zoom y desplazamiento; el toque largo abre el menú (copiar, pegar, borrar…). El gizmo Q/W/E/R se ve en todos los anchos.
- **Una cabecera:**
  - volver, título, modo, nivel con «+ Nivel», deshacer, rehacer, Guardar y «⋯»;
  - Archivo · Editar · Ver · Ventana · Ayuda salen de un solo árbol (`camera_plan_editor_header.dart`): en el Mac van a la barra de menús del sistema, en los demás a «⋯»;
  - se quitaron unas 22 acciones del AppBar, la barra de abajo y la hoja Añadir.
- **Teclas:** 1 y 2 cambian de modo desde la planta; las posiciones pasan a ⌥1–⌥9; Atajos al día.
- **Glosario e iconos:**
  - un icono de contorno por concepto (`studio/stage_icons.dart`);
  - Borrar, Seleccionar, Falso color, Forjado, Hueco en pared o en forjado, Lugar tipo y «Vincular a plano»;
  - `lukaBridge` → `irisStage` (ARRI LUKA se queda donde es el producto real).
- **Toque de 44 pt o más:** divisores, cerrar pestaña, gizmo 2D, paleta, mesa de luces y tira de planos.
- **Pruebas:** `test/camera_plan/stage_touch_studio_test.dart` (1440, 1180, 1080, 820 y 390; pellizco, dos dedos y toque largo; 1 y 2). Suite 2241 en verde, analyze 153, `check_architecture` sin violaciones.

Hecho después (Paso 5, 2026-11-30):
- **Lugar tipo:** una hoja con la miniatura de cada lugar, por grupos (`arch/recipe_controls.dart`). Sustituye al diálogo largo.
- **Textura por foto:** en Detalles, bajo Transformar («Material · foto»), con `PhotoTextureButtons`. Es el mismo bloque que en el 3D a pantalla completa.
- **Escaneos:** en Biblioteca › Escaneos: importar, crear desde fotos, sacar la planta de una captura y, en el iPhone, capturar. Si el 3D no está abierto, se abre (`scanRequests`).
- **La ficha del set** en IRIS Stage abre en el último modo usado (`StageLayouts.lastMode`).
- **Giro:** en el estudio solo está en Transformar. El deslizador y los ±15° quedan fuera de Detalles.
- **La cabecera de la Biblioteca:** en paneles estrechos, la búsqueda va arriba y los grupos debajo.
- **En el ordenador** (Mac, Windows), siempre el dock, aunque la ventana sea estrecha. Al pasar al raíl se rehacía el 3D y WebKit se caía en el Mac (macOS 26, 2026-11-30).

Falta:
- Probar en el iPad (con aviso antes de instalar) y en el Mac con la app de prueba.
- Ajustar los mandos de un escaneo ya puesto (calibrar, alinear). Siguen en el 3D a pantalla completa.

## UI.9 · Pulido tras las capturas del Mac (2026-11-30)

Daniel comparó las capturas de Arquitectura y de Cámara y luz. Cambios:
- **El mismo esqueleto en los dos modos** (layouts, versión 3):
  - a la izquierda, Herramientas;
  - a la derecha, En la escena y Detalles;
  - abajo, Biblioteca en Arquitectura y Mesa de luces en Cámara y luz.

  Planos ya no se abre por defecto: la tira de arriba hace su papel.
- **La fila de capas, según el modo:** en Arquitectura, sin Luz, Posición ni Cámara.
- **Marcar zona:** sin zona, es un chip «Marcar zona» en vez del aviso a todo el ancho.
- **La barra del 3D** en el estudio, sin deshacer ni rehacer: ya están en la cabecera.
- **Herramientas en Cámara y luz:**
  - LUCES va antes que SUJETOS;
  - el Reparto se pliega cuando son más de 6 y va en chips;
  - el Fotómetro, junto a Medir.
- **Arquitectura:** la Puerta abierta y las Rejas pasan a la Biblioteca › Huecos.
- **Rótulos:**
  - En la planta, el nombre de cada luz; el color y la intensidad, al seleccionarla.
  - Un rótulo que pisa a otro no se pinta.
  - En Arquitectura no se rotulan las luces.
  - En el 3D en Maqueta, focos, personas y alturas solo del seleccionado, salvo con «Nombres».
- **En la escena:** lo del modo, delante; lo del otro modo, plegado. La línea de assets solo sale cuando hay alguno.

## UI.10 · Trackpad y pantallas más claras (2026-11-30)
- **El 3D con el trackpad del Mac:** dos dedos giran la vista, Mayúsculas con dos dedos la desplazan y el pellizco acerca o aleja. La rueda del ratón sigue como antes.
- **El cubo de vistas** se oculta en «Por la cámara».
- **Las vistas del 3D** (Iso, Arriba, Frente, Lado…) van en un solo menú, en vez de la fila de botones.
- **Rótulos en el 3D:** solo sale el de lo elegido, salvo que «Nombres» esté activo.
- **La Mesa de luces:**
  - con ancho, cada foco ocupa una sola fila: color, nombre, nivel, % y encendido;
  - dos focos que se llaman igual llevan su número («· 1», «· 2»).
- **Detalles en Arquitectura, sin nada elegido:** explica qué se puede tocar, en vez de enseñar la lista de material de luz.

## UI.11 · Plantas de luz y cámara rediseñada (2026-11-30)
- **Índice:**
  - el selector pasa a «Lugares / Guion»;
  - buscador de escenas;
  - cada escena se nombra por lo que la distingue, con el momento y el arranque de la descripción o de la acción (`PlanSceneTitles`), en vez del encabezado entero.
- **Cabecera de la escena:** una tarjeta con el número, el lugar, de qué va, etiquetas (exterior, noche, planos, sets) y el plano maestro dentro.
- **Sets:**
  - van delante, en tarjetas grandes que llenan el ancho;
  - cada tarjeta lleva la planta, el estado, el número de luces, sus planos y «Abrir en IRIS Stage».
- **«Añadir set»:** una sola tarjeta que reúne nuevo, otro de la localización y pegar. Soltar planos encima crea uno nuevo con ellos.
- **«Sin luz»:** una franja fina para soltar planos; si tiene planos, pasa delante como bandeja.
- **Bocetos:** van al final.

## UI.12 · 3D de sets y lugares, pantallas de lugar y proyecto, IRIS Stage plano a plano (2026-12-01)
- **La cámara del 3D** ya no es un cubo: cuerpo, objetivo con matte box, visor, monitor y piloto, sobre un trípode que siempre queda vertical. Con «Conos de luz», también enseña lo que abarca.
- **«Ver en 3D»** (`PlanView3dButton`):
  - en la localización, abre su entorno;
  - en cada tarjeta de set (escena y localización), abre el esquema de luz;
  - en Todo el proyecto, abre cada localización y cada set.
- **La localización:**
  - la cabecera es una tarjeta con color, números, plano maestro, 3D y Mapa;
  - los sets van en tarjetas grandes (`PlanCardGrid`) con «Abrir planta» y 3D;
  - «Añadir set» es una tarjeta, como en la escena.
- **Todo el proyecto:**
  - cada localización es una tarjeta con barra de color;
  - cada set se pliega;
  - las escenas van en una fila compacta (`PlanSceneBlock(compact)`) con sus tiros de luz como chips.
- **IRIS Stage plano a plano:**
  - ◀ ▶ (o ⇧← ⇧→) pasan de escena por el orden del guion; ← → pasan de plano;
  - desde un plano, los demás se abren con su propia luz y cámara (antes se veían con las del abierto);
  - la barra enseña la exposición (EV · T) y «Mover cámara», que mira por la del plano para pilotarla;
  - la Mesa de luces sale también a pantalla entera.
- **«Solo este plano»:** un interruptor en la barra y en la mesa. Encendido, lo que se cambie de una luz (en el 3D o en la mesa) se guarda como ajuste del plano y el set no cambia. Los focos ajustados llevan una chincheta. Apagado, se cambia la luz del set. No necesita esquema nuevo.

## UI.13 · El VF de IRIS Stage (2026-12-01)
- **VF:** mirar por una cámara a pantalla entera. La cabecera dice «VF · lugar». Se quita la lista de elementos, con sus prácticas. El lateral solo lleva la cámara, la imagen y la mesa de luces. En la barra, «3D libre» sale del VF.
- **Panel de cámara** (`StageVfPanel`), que se guarda en la cámara:
  - óptica (18–135);
  - diafragma por tercios;
  - foco (con «Al actor»);
  - altura;
  - profundidad de campo.
- **Exposición real con ND:**
  - el T expone como en la cámara;
  - el ND es Auto, Sin o A mano:
    - Auto pone los stops enteros que sobran en el sujeto (`VfExposure`, ND 0.3 por stop) y sigue al T y a la luz;
    - A mano se sube y se baja de stop en stop;
  - una línea dice si está bien expuesto o cuánto sobra o falta.
- **Moverse sin salir del VF:**
  - arrastrar mira;
  - dos dedos del trackpad hacen de dolly (adelante, atrás y a los lados), y con Mayús suben y bajan;
  - el pellizco avanza sin tocar la óptica;
  - W A S D Q E como antes.
- **Desenfoque:**
  - se mezcla la imagen ya expuesta, así que encenderlo no cambia la luz;
  - limpia los valores que se salían del medio float (las manchas negras);
  - 64 muestras giradas por píxel y lo de delante se respeta;
  - radio de hasta el 2,5 % del marco.
- **Conos:** por la cámara no se ven los conos de luz ni los de otras cámaras.
- **ISO en el VF:** chips de ISO de cine más el nativo. Una línea dice de dónde sale:
  - el nativo del cuerpo del equipo del proyecto (enlazado o por letra);
  - el de Ajustes de planta;
  - el elegido para esa cámara en la planta.

  «Volver a…» deja el que vale sin tocar nada. El 3D en el VF expone con la cámara por la que se mira (su ISO, obturación, fps, ND y T), y el ND Auto sigue al ISO.
- **Tras la prueba (2026-12-01):**
  - **Cámara 3D:** la cámara del 3D miraba al revés; `lookAt` apunta el +Z del grupo y el cuerpo se hizo hacia −Z, así que ahora se da la vuelta.
  - **Luz real:** cuando no caben todas las luces de verdad, primero van los focos (los más fuertes antes) y luego las prácticas y farolas repartidas. El foco rojo ya no se queda fuera del VF.
  - **Datos de cámara en el VF:** como el visor de una ARRI. Arriba van FPS, SHUTTER, IRIS, EI y ND; abajo, FCL, la cámara, el foco y el formato.
  - **VF pequeño:** «Por la cámara» lleva «VF IRIS Stage», que abre el VF grande en esa cámara. «Para el storyboard» solo sale en el VF grande.

## UI.14 · IRIS Viewfinder: arreglos, control, planta viva, animación y cobertura (2026-12-01)
- **T1 · Arreglos (2639e83):**
  - **Entrar en el VF:** el visor ya no se rehace al entrar en el VF ni al partir la pantalla. El cuerpo tiene siempre la misma forma y el `Plan3dView` lleva un `GlobalKey`.
  - **Luces:**
    - Las luces reales se recuperan si va holgado.
    - Primero se encienden las que están en el encuadre.
    - El visor que está tapado se pausa.
    - «LUZ n/m» sale en ámbar si faltan.
  - **Escenas:** un botón «Escenas» abre todos los planos en orden de guion. Mientras carga la planta nueva no se guarda nada.
- **T2 · Trackpad (2639e83):** Cmd + dos dedos en el Mac, o Alt en Windows, camina por el set, a ras de suelo.
- **T3 · La planta junto al VF (2639e83):**
  - zoom hasta ×6 y desplazamiento;
  - se arrastran actores y cámaras;
  - al tocar un foco salen sus controles (Mesa de luces);
  - el divisor se puede arrastrar.
- **T4 · Animación de las marcas:**
  - **Quita «Grabar movimiento».**
  - **Ritmo:** cámara y actores van de marca en marca a paso de persona (1,2 m/s; la cámara 1 m/s), con 0,5 s de pausa en cada marca.
  - **Mandos y vistas:** ▶, barra de tiempo, ½×/1×/2× y «parar en cada marca», en la planta, en la planta del VF y en el 3D. El 3D mueve cámara y actores sin recargar (`iris.pose`).
  - **Código:** `plan_blocking.dart`, `plan_playback_bar.dart`.
- **T6 · Cobertura de la lente:**
  - **Lo que guarda la cámara:** el círculo de imagen de su lente (el del catálogo o el típico de su formato, «estimado») y el modo de sensor. El encuadre y el ángulo usan el ancho y el alto del modo.
  - **En el panel del VF:** «Modo de sensor» y la línea «Cubre», «Viñetea las esquinas» o «Portholing», con la regla del laboratorio de lentes.
  - **En el visor:** el VF y la foto para el storyboard oscurecen fuera de la elipse del círculo (con el squeeze), y la barra de datos avisa con VIÑETEO o PORTHOLE.
  - **Corrección en el laboratorio:** las anamórficas contaban su squeeze dos veces en el ángulo horizontal.
  - **Código:** `plan_lens_coverage.dart`.
  - **Límite:** un zoom tiene un solo círculo, así que su cobertura es aproximada.
- **T5 · Logo de IRIS Viewfinder (v2, tras la revisión de Daniel):**
  - **Diseño:** «IRIS» en cursiva gruesa entre marcos de encuadre anidados, con un ocular y el eje óptico en el azul de la app (#2997FF), sin elipse sobre las letras ni naranja.
  - **Icono:** un medallón ovalado de doble aro con el diafragma.
  - **Archivos:** `docs/branding/iris_logo.svg` e `iris_icon.svg`.
  - **En la app:**
    - el `IrisViewfinderMark` va en la cabecera del VF;
    - en `viewer.js` va tenue en la esquina del marco;
    - el botón pasa a llamarse «IRIS Viewfinder».
  - **Pendiente:** decidir si es el logo de toda la app.

## UI.15 · Logo v3 y guías del visor (2026-12-01)
- **Logo v3 (tras la revisión de Daniel):**
  - **El icono:** en lugar del medallón va el logo de la app, en trazos: el objetivo de frente con su reflejo azul y el diafragma pequeño (`IrisLensPainter`).
  - **IRIS:** las letras con el estilo de ARRI dentro de los marcos al estilo de Panavision, como hasta ahora.
  - **Lo que se quita:** el ocular azul de detrás de las letras y la raya del eje óptico.
  - **Lo que se queda:** la tipografía de IRIS y la de VIEWFINDER.
  - **En el visor:** va como la marca bajo el monitor de una ARRI: centrado bajo la franja de datos de abajo, con VIEWFINDER pequeño encima e IRIS en su marco con el objetivo arriba a la derecha. El marco sube para dejarle sitio; la imagen se corre igual (`setViewOffset`), así que el eje de la cámara sigue en el centro del marco. En ventanas pequeñas no sale.
- **Guías del visor, como en una ARRI:**
  - **En el panel del VF, sección «Fuera del marco»:** la opacidad de lo de fuera, de 0 a 100 % (45 % de fábrica).
  - **Guías:** tercios, cruceta grande, cruceta pequeña y punto central, cada una con un filo oscuro para que se vea sobre cualquier fondo.
  - **Colores:** el de la cruceta y el del punto, a elegir entre blanco, rojo, verde, amarillo, azul y negro.
  - **Dónde se guarda:** en los ajustes de la app (`vf.*`), que valen para todos los proyectos. Se mandan al 3D con `iris.set({guides})`.
  - **Código:** `rig/vf_guides.dart`.
- **El 3D y el VF, cada uno en su visor:**
  - **Antes:** el 3D se convertía en el VF al mirar por una cámara, y en el estudio el panel 3D y «Por la cámara» podían acabar los dos con el marco y los datos encima.
  - **Ahora:** el 3D no mira nunca por cámaras (`onLookCamera`). Elegir una cámara abre el VF en un visor propio, al lado del 3D, que sigue libre.
  - **En la cabecera:** «Solo el VF» o «3D y VF a la vez», y cerrar el VF. «3D libre» dentro del VF también lo cierra.
  - **Al llegar desde «IRIS Viewfinder» o desde un plano:** se abre el VF solo, con el 3D escondido detrás, sin cerrarse.
  - **En el estudio:** elegir una cámara desde el panel 3D abre IRIS Viewfinder; «Por la cámara» sigue siendo el VF pequeño.

## UI.16 · Tarjetas de plano, planos en el VF y laboratorio en el visor (2026-12-04)

- **Tarjeta de plano tipo fotograma** (`shot_frame_card.dart`), la misma en la tira de la planta y en la del 3D/VF. La imagen (storyboard, referencia o, si no, su planta) ocupa la tarjeta. Encima van el número («3·2»), la bombilla si el plano tiene luz propia y las cámaras («CAM A»); abajo, una franja oscura con lo que pasa (descripción o acción, `shotTitleOf`), el tipo (encuadre · óptica · movimiento) y los botones.
- **Cambiar de plano dentro del VF.** Al llegar a otro plano el VF ya no intenta volver a la cámara del anterior (la vista inicial se usa una sola vez) y mira por la del plano nuevo. La pantalla solo cierra el VF si, medio segundo después, de verdad ya no mira por ninguna cámara.
- **Varias cámaras del set, cada una de sus planos.** En el VF de un set, la cámara por la que se mira queda seleccionada. La tira del VF usa la misma vinculación que la planta (`PlanStripLink`): «Cámara C» la pone en un plano, «Quitar C» se la quita y «+ cámara» crea en el set una cámara nueva ya de ese plano.
- **Marco del sensor entero en el VF.** Si el modo de sensor recorta (S35 en una LF, 4K 16:9 en Open Gate), un marco discontinuo «SENSOR» enseña lo que ve el sensor alrededor de lo que se graba. `applyMode` guarda el sensor entero (`sensorFullWidthMm`/`HeightMm`) y la resolución del modo (`sensorModePx`). La franja de datos dice el modo con su resolución y, con una anamórfica, `DSQZ 2.0×`; la imagen se ve siempre desanamorfizada. El viñeteo y el portholing siguen como en UI.14.
