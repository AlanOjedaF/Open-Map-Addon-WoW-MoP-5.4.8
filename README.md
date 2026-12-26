# Addon de WoW MoP 5.4.8

Addons para World of Warcraft: Mists of Pandaria **5.4.8 (18414)**.

| Addon | Versión | Descripción |
|---|---|---|
| [MapaContinuo](MapaContinuo) | 1.4.0 | Mapa del mundo continuo, con zoom y desplazamiento |
| [MejorEquipo](MejorEquipo) | 1.1.0 | El mejor equipo para tu clase, especialización y nivel, y cómo conseguirlo |

## MapaContinuo

Un solo mapa del mundo sin saltos entre zonas, inspirado en OpenMap.

- Misiones en el mapa: las que ya tienes y las que puedes aceptar.
- Línea hacia el siguiente objetivo, para saber a dónde ir.
- Rutas de barcos y zepelines.
- Jefes en el mapa de las mazmorras; su icono se vuelve gris al derrotarlos.
- Búsqueda de zonas y ciudades.
- Español e inglés, con un botón para cambiar de idioma.

### Instalación

1. En esta página, pulsa **Code → Download ZIP** y descomprime el archivo.
2. Copia la carpeta `MapaContinuo` dentro de `Interface\AddOns` de tu juego.
3. Cierra el juego por completo, vuelve a abrirlo y activa **Mapa Continuo** en la lista de addons.

### Comandos

| Comando | Qué hace |
|---|---|
| `/mapa` | Abre o cierra el mapa |
| `/mapa tecla` | Elige si la tecla del mapa abre este mapa o el normal |
| `/mapa rutas` | Muestra los barcos y zepelines de las dos facciones o solo los tuyos |
| `/mapa linea` | Muestra u oculta la línea al siguiente objetivo |
| `/mapa disponibles` | Muestra u oculta las misiones que puedes aceptar |
| `/mapa idioma` | Cambia entre español e inglés |

### Créditos y licencia

Los datos provienen de Questie / QuestieDB, LibTourist-3.0, LibBabble-SubZone-3.0 y del cliente 5.4.8.
Idea original: OpenMap. Licencia [GPL-3.0](LICENSE).

## MejorEquipo

Te dice qué equipo te conviene en cada hueco según tu clase, especialización y nivel, y dónde conseguirlo. Inspirado en Forever Leveling BiS.

- Las 11 clases y todas sus especializaciones, del nivel 1 al 90.
- Compara cada objeto con lo que llevas y marca tus 3 mayores mejoras.
- Cómo conseguirlo: misión, jefe, vendedor, profesión o botín, con zona y coordenadas cuando se conocen.
- Marca el punto en TomTom, si lo tienes, o en el mapa del juego.
- Filtros por procedencia, por tipo de armadura y para ver solo lo que mejora tu equipo.
- Español e inglés, con un botón para cambiar de idioma.

### Instalación

Igual que MapaContinuo, pero con la carpeta `MejorEquipo`.

### Comandos

| Comando | Qué hace |
|---|---|
| `/bis` o `/mejorequipo` | Abre o cierra la ventana |
| `/bis boton` | Muestra u oculta el botón del minimapa |
| `/bis ayuda` | Muestra u oculta la comparación al pasar el ratón por un objeto |

### Limitaciones

- Los valores de las estadísticas son aproximados, no simulaciones de combate.
- No salen los objetos sin procedencia conocida ni las reliquias familiares.
- Parte de las procedencias viene de MoP Classic, así que tu servidor puede ser distinto.

### Créditos y licencia

Los datos provienen del cliente 5.4.8 y de Questie / QuestieDB. Licencia [GPL-3.0](LICENSE).

---

**English:** *MapaContinuo* is a seamless, zoomable world map for WoW MoP 5.4.8, with quests, a guide line to the next objective, ship and zeppelin routes, and dungeon bosses. Copy the `MapaContinuo` folder into `Interface\AddOns`. Type `/mapa` to open it and `/mapa lang` to switch language.

*MejorEquipo* (Best Gear) shows the best gear for your class, spec and level, and how to get it. Copy the `MejorEquipo` folder into `Interface\AddOns` and type `/bis`; the button at the top right switches language.
