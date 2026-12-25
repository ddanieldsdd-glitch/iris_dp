# Plan BN · Cuadernos

Pedido el 2026-12-19; fase 1 escrita el 2026-12-20 (sin publicar). Cuadernos por área, al estilo de GoodNotes. Rodaje como gaffer: 12 de febrero de 2027.

## Estructura

Cuaderno → apartados → páginas.

- **General** del proyecto.
- **Localizaciones:** un cuaderno por localización, con los apartados que se quieran (por defecto, sus sets).
- **Planta de cámara y luz:** apartados por escena. Aquí se ven los bocetos a mano que ya existen (`LightSetups.kind = boceto_mano`), sin moverlos ni duplicarlos.
- **Equipo y material.**
- **Sin ordenar:** lo volcado deprisa desde la estantería, para repartirlo después.
- Los que se quieran añadir. Al eliminar uno, sus páginas pasan a Sin ordenar.

Los cuadernos fijos no se crean vacíos en la base: nacen con su primera página, con uid derivado del proyecto y el área (o la localización), para que dos aparatos no creen dos. Todos se ven en Documentos para el rodaje.

## La página

- Papel de proporción fija: blanco, rayado, cuadriculado o de puntos. Se escribe, se dibuja, se teclea y se ponen imágenes en cualquier sitio.
- Es el folio del storyboard (`SketchSheetScreen`, `purpose: notebook`) con `AnnotationDocument.boxes`: imágenes y textos que se mueven, escalan, giran y se fijan al papel. Las imágenes se guardan por referencia (`AnnotationImageFiles`), no por ruta.
- Barra corta: lápiz, subrayador, goma, lazo, texto, imagen y sellos. Los pinceles de Procreate quedan detrás de «Más».
- Vínculos por página, por uid: escena, plano, fragmento del guion literario, planta, set, localización o jornada. Nace con el del sitio donde se crea.
- Marcas: por pasar a limpio y duda.
- El buscador mira títulos, textos tecleados, vínculos (con la frase del guion) y apartados. Lo escrito a mano, todavía no.

## Datos

- `Notebooks`, `NotebookSections`, `NotebookPages` y `NotebookImages` en el esquema 67, aún sin publicar; viajan con `NotebookBundle`.
- Se sincroniza por página. Dos personas a la vez en la misma página: gana la última.
- El dibujo de cada página es un PNG con sus trazos al lado, como los bocetos. Si los trazos aún no han bajado, la página avisa y no se abre en blanco.
- Mientras se dibuja, los trazos se guardan solos cada 5 segundos.

## Cuaderno continuo (propuesta del 2026-12-20, pendiente del visto bueno)

Daniel quiere bajar por las hojas de un cuaderno, añadirlas y editarlas sin salir, con los lápices del storyboard, entre varios aparatos y con PDF. Modelo: GoodNotes.

### CC.1 Hojas seguidas (escrita)

- Una pantalla por cuaderno (`SketchSheetScreen.openNotebook`, con las hojas en `sketch_sheet_pages.dart`). Las hojas van una debajo de otra, con su apartado como separador; el zoom es del cuaderno entero.
- Cada hoja cercana a lo que se ve tiene su lienzo; las demás enseñan su imagen guardada. El lápiz escribe en la hoja que toca, que pasa a ser la activa: sobre ella actúan las herramientas.
- El folio es el mismo del storyboard: pinceles, pinceles propios y colores recientes son comunes. El storyboard no cambia por fuera.
- Con Apple Pencil, un dedo baja y el lápiz dibuja. Sin lápiz, dos dedos bajan; mano fija en la barra para solo leer. En el Mac, rueda o trackpad, Av Pág y Re Pág.
- Añadir hoja: tirando hacia arriba cuando ya se está al final (llegar bajando deprisa no añade), con «Añadir hoja», con el «+» entre dos hojas y en la barra. Hereda papel, apartado y vínculos.
- Tira de hojas: saltar, reordenar manteniendo pulsado, duplicar, eliminar con deshacer. Mover a otro cuaderno sigue en la vista por apartados.
- Los trazos se guardan cada 5 s y la hoja entera a los 20 s sin tocarla, al pasar a otra y al salir. Si falla, avisa antes de cerrar. Deshacer va por el cuaderno, en el orden en que se hizo.
- Lo que llega al sincronizar entra solo en las hojas sin cambios pendientes. Una hoja que aún se está bajando se ve, pero no se edita.

### CC.2 Imágenes, texto y lazo entre hojas

- Pegar donde se toca (menú al mantener pulsado), varias fotos a la vez, arrastrar desde otra app en iPad y Mac, recortar.
- Copiar, cortar y pegar lo elegido con el lazo entre hojas y cuadernos.
- Texto que se escribe en la propia hoja, sin ventana.

### CC.3 PDF (escrita)

- Pantalla «Exportar en PDF» (`notebook_export_screen.dart`): hojas por cuaderno y apartado, todas marcadas de partida; índice y pie opcionales; «Ver» y «Exportar».
- Se llega desde el cuaderno abierto (tira de hojas y panel de papel), la vista por apartados (entero o un apartado), la estantería, el resultado de una búsqueda o filtro («Sacar estas en PDF») y el centro de exportación.
- Una hoja por página en A4, vertical o apaisada según la hoja, a unos 200 puntos por pulgada. Índice con vínculos y marcadores: cuaderno › apartado › hoja.
- El dibujo sale como imagen (los pinceles no existen en PDF); el texto tecleado va además invisible en su renglón, para buscarlo y copiarlo. Lo escrito a mano no se puede buscar.
- Una hoja cuyos trazos no han bajado sale con su imagen guardada; si no hay nada, lo dice. La pantalla avisa antes.

### CC.5 En el iPad con el lápiz (2026-12-20, escrita; sin probar en un iPad real)

- La mano apoyada no cuenta (`sketch_sheet_touch.dart`): con el lápiz puesto, y 0,7 s después, los toques no mueven, no deshacen ni cortan el trazo. Si la palma llegó antes que la punta, la hoja vuelve a su sitio. Opción «Mover solo con dos dedos». Vale también para el storyboard.
- Pinceles a mano en la barra (hasta 8, los de la biblioteca del storyboard; se quitan manteniendo pulsado). Goma de trazos enteros: una pasada, un paso de deshacer. Doble toque o apretón del Pencil: goma y vuelta.
- En los cuadernos quedan sueltos los últimos 240 trazos, o menos si pesan; los anteriores se funden en el papel y ya solo se borran con la goma normal.
- Mantener pulsado o botón derecho: pegar imagen o texto ahí, escribir, foto, moodboard; sobre algo puesto: mover, editar, copiar, quitar. Lo pegado se arrastra con el dedo, el lápiz o el ratón, y un toque fuera devuelve el pincel.
- El texto se escribe sobre la hoja (`sketch_sheet_text.dart`), sin ventana aparte; en el iPhone se acerca mientras tanto.
- «Ver todas las hojas» (`notebook_overview.dart`): cuadrícula para abrir, ordenar arrastrando, duplicar y eliminar.
- En Documentos y en la estantería, lo último son cuadernos, no hojas. Un cuaderno vacío se abre ya con su primera hoja.

### CC.4 A la vez en varios aparatos

- a) Ver en vivo con el canal que ya usa el folio (`LiveDrawingSession`), con clave por hoja: cada uno en su hoja, viendo las de los demás y quién está dónde.
- b) Dos en la misma hoja: mezclar por elemento (trazos y cajas ya tienen id), con lista de borrados. Lo mismo al guardar y al volver de estar sin conexión, en lugar de que gane la última hoja entera. Si los dos mueven la misma imagen, la última.
- En las hojas de cuaderno no se pueden fundir los trazos antiguos en una imagen (`bakeOldStrokes`) sin más: lo fundido ya no se puede mezclar. Solo se funde en memoria.
- Solo quien puede editar el proyecto; los demás miran.

### Orden

CC.1 y CC.3 antes del rodaje; después CC.2 y CC.4a; CC.4b, la más delicada, con pruebas de pérdida de datos antes de publicar. Cada fase se prueba en el iPad de verdad con el lápiz.

## Fases

1. (Escrita.) Estantería, apartados y páginas; escribir, dibujar, texto e imágenes; crear página desde escena, set, localización, planta y Equipo; todo en Documentos › De pre.
2. Pasar a limpio (crea el esquema en su set con la página debajo, `PlanImages`), plantilla «Cómo afrontar la secuencia», dudas juntas, vistas por escena y jornada, PDF.
   Además: buscar en lo escrito a mano y en el texto de las imágenes, reconocido en el propio aparato.
3. Importar un PDF y anotarlo; plantas, material y montajes vivos en la página; compartir con los eléctricos.

1 y 2, en la publicación de finales de enero junto a la lista de material.

## Aparcado

La lista de Cámara y ópticas: lo escrito está en `docs/aparcado/material-camara.patch` (se aplica sobre 2c66476, sin pantalla ni pruebas).
