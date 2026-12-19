# Lista de material del gaffer

Pestaña «Material», la primera de Equipo. Aprobado por Daniel el 2026-12-19, para un rodaje del 12 de febrero de 2027.

## Fases

1. **Lista y LED.** Hecha (rama `plan/lista-material`, sin publicar): bloques, cantidades, estado, casa, notas, totales y catálogo LED con fuentes.
2. **Plantas, Stage, LUKA, PDF y Excel.** Las luces de la lista salen primero en la planta, «3 de 4 colocadas» y aviso si te pasas; lista para la casa de alquiler. Publicar 1 y 2 a finales de enero.
3. HMI, tungsteno y fluorescencia con ficha completa.
4. Hierros y grip.
5. Difusión, telas y gelatinas.
6. Otros, y comparar con lo reservado.

Adelantado el 2026-12-19, al llegar la lista del director de foto («A través de la caseta» v5): catálogo de 62 utensilios (parte de las fases 4, 5 y 6), «por definir» y pegar una lista.

Tras cada fase, Daniel la prueba y se corrige.

## Cómo está hecho

- Tabla `MaterialItems` (esquema 67). Lo del catálogo tiene uid `light-<externalId>`, para que dos aparatos que añaden la misma luz hablen de la misma línea. Se borra con `deletedAt`.
- Viaja en el bundle como `materialItems` (`MaterialBundle`), con las reglas de las reservas: ausente no borra.
- La línea apunta a la luz por `externalId` y guarda una copia mínima de su ficha (`specsJson`), por si el otro aparato no la tiene.
- Los kW y amperios suman el consumo máximo de red; si la ficha no lo publica, la potencia nominal, y se avisa. Amperios a 230 V sin factor de potencia.
- La lista no toca `ProjectEquipment`.

- `assets/catalog/gear.json`: utensilios. Se edita a mano, no sale del Excel ni de `build_catalog.py`. Las cifras son de un modelo de referencia con su enlace; lo que el fabricante no publica se deja vacío. `aliases` = cómo se llama en el set; cada alias tiene que reconocer su utensilio (hay prueba).
- Los utensilios no pasan por la base: la línea guarda `catalogRef = gear-<id>`.
- **Por definir**: estado `undecided`, o cantidad 0 (se enseña «?»). Un foco sin modelo no suma consumo, y se avisa. Al saber el modelo, «Elegir el modelo del catálogo» convierte la línea y guarda cómo se pidió.
- **Pegar una lista** (`material_import.dart`): apartados, «x8», paréntesis y «por terminar de definir», en la línea o en el apartado entero. Una pregunta, un «o» o la falta de cantidad dejan la línea por definir. Lo repetido se suma y se dice. Al volver a pegar solo cambia la cantidad de lo que ya estaba; no toca estado, casa ni notas, ni borra lo que falte.
- La lista real está en `test/equipment/material/lista_caseta_v5.txt` y es la prueba del lector.

## Por confirmar con la casa de alquiler

- «Led con montura bowens 400w» y «Spot light»: sin modelo.
- Qué es «Universal», y qué modelo de Maffer y de pinza Gaffer traen.
- Si los palios 3×3 son de 3 m o de 12 pies (3,66 m), y qué telas incluyen.
- Brazo mágico: sale dos veces (8 + 4).
- Consumo de las máquinas de humo, canales de la mesa dimmer y bombillas.

## Para la fase 2

- `projectEquipment` viaja en el bundle con el **id local** de la luz, que puede ser otro en otro aparato. Al conectar las plantas, usar la lista (por `externalId`) y arreglar eso.
- El reparto eléctrico de la planta usa la potencia nominal; pasarlo al consumo máximo.

## Adelantado: lista en papel y montajes en 3D (2026-12-19)

- **PDF y Word** de la lista (`material_export.dart`): una tabla por apartado,
  lo por definir en amarillo, totales arriba; toda la lista o solo lo que
  falta.
- **Montajes 3D** (`features/equipment/rigging/`, `assets/viewer3d/rigging.js`):
  un top light contado en 10 pasos con animación, texto y qué comprobar. Se
  cambian foco (de la lista), cantidad, medidas, alturas, orden y textos; se ve
  en un suelo vacío o dentro de un esquema de luz; los pasos salen en PDF o
  Word con una imagen cada uno. Tabla `RigPlans` (esquema 67, viaja en la
  sincronización).
- El orden es el del gaffer; el cableado va tras colgar los focos y «Probar
  abajo» lo añade IRIS. El peso que se enseña es solo el conocido (focos, big
  ben y palio): no es un cálculo de carga.
- Pendiente: otros montajes (solo hay top light cuadrado) y sacar del montaje
  el material que falta en la lista.
