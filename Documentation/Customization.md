# Personalización en Jack (modo Normal)

## Guía rápida

Abre **Ajustes → Personalización**. Pulsa **Nuevo** para crear un mod y personaliza el tema, la distribución y los comandos con los controles rápidos. También puedes editar el JSON directamente: Jack valida y guarda los cambios automáticamente 180 ms después de que dejes de escribir. Un JSON inválido muestra el error y conserva la última versión válida.

Puedes activar varios mods a la vez. El orden de la lista determina la prioridad: el último mod habilitado gana cuando varios definen el mismo campo; los campos que omite no borran los anteriores. **Restablecer** desactiva las personalizaciones y vuelve a los valores normales sin borrar los mods ni sus archivos.

Los mods se guardan en la carpeta de datos de Jack, en `Customization/Packs/`. Los cambios que hagas allí se detectan en vivo, incluso si el archivo se reemplaza atómicamente. Desde Ajustes puedes **Importar** un JSON o **Exportar** un mod para compartirlo o guardarlo en otro lugar.

Los comandos `prompt` aparecen como plantillas para los agentes: escribe `!nombre argumentos` en un chat y Jack sustituye `{{args}}` por esos argumentos. Los comandos `terminal` se usan sin argumentos, como `!repo_status`; en la interfaz Terminal también están disponibles en el menú **Mis comandos**. El contenido del comando de terminal se conserva literal y Jack no lo ejecuta al importar ni al cargar un mod.

Los campos `workspacePosition`, `workspaceWidth`, `workspaceHeight` y `explorerVisible` solo afectan a la distribución cuando hay paneles de chat. `sidebarPosition`, `sidebarWidth`, `sidebarVisible` y `statusBarVisible` también se aplican en Terminal. La escena de Oficina conserva su diseño propio.

La personalización solo está disponible en el modo Normal; no añade controles ni tareas a Light. Puedes probar el [ejemplo Neon Workspace](../Examples/Mods/neon-workspace.json), que incluye tema, distribución y un comando de cada tipo.

## Crear un mod con el agente

Escribe `!mod crear un panel oscuro con acento verde` en un chat de un proyecto local. Jack le pasa al agente el esquema completo con sus límites y le pide que deje el JSON en `mods/<id>.json` **dentro del proyecto**: el agente no toca la carpeta de datos de Jack ni `enabled.json`. Cuando termine, corre `!mod instalar mods/mi-tema.json` y Jack valida el archivo, lo copia a `Customization/Packs/` y lo activa.

- La ruta de `!mod instalar` debe ser relativa y quedar dentro del proyecto; Jack rechaza rutas absolutas, segmentos `..` y enlaces simbólicos.
- Si el JSON no cumple el esquema, la instalación falla sin tocar los mods existentes y el error aparece en el chat.
- Repetir la instalación con el mismo `id` reemplaza ese mod, igual que **Importar** en Ajustes.
- `!mod listar` muestra los mods con su estado y cualquier error de carga; `!mod` sin argumentos repite el uso.
- `mods/` es una carpeta de tu proyecto: añádela al `.gitignore` si no quieres versionar los borradores.

En Light el comando no aparece en la lista de `!` y se rechaza si lo escribes.

## Formato del paquete JSON

Cada archivo UTF-8 debe contener `schemaVersion`, `id`, `name` y `commands`. No se generan valores por defecto para esos campos al importar; `commands` puede ser un arreglo vacío. `schemaVersion` debe ser `1`. `author`, `theme`, `layout` y `office` son opcionales. Los campos de `theme` y `layout` también son opcionales: si se omiten, se conservan los valores normales o el valor definido por un mod anterior.

- `id`: de 1 a 64 bytes ASCII, solo letras minúsculas, números, `-` y `_`. Debe coincidir con el nombre de archivo `<id>.json`; el uso de minúsculas evita colisiones en APFS.
- `name`: de 1 a 120 bytes UTF-8. `author`, si se incluye, también admite hasta 120 bytes.
- El paquete completo puede ocupar hasta 1 MiB y contener hasta 100 comandos.
- `theme.appearance`: `system`, `light` o `dark`. Los colores admiten `#RRGGBB` y `#RRGGBBAA`.
- `layout.interface`: `basic`, `ice`, `terminal`, `office` u `office2D`.
- `layout.sidebarPosition`: `left` o `right`; `workspacePosition`: `right` o `bottom`.
- `sidebarWidth`: 210–400; `workspaceWidth`: 300–1200; `workspaceHeight`: 180–700.
- Los booleanos de layout son `sidebarVisible`, `statusBarVisible` y `explorerVisible`.
- Cada comando contiene `name`, `title`, `kind` y `content`. El nombre es un identificador ASCII de 1–64 bytes, único sin distinguir mayúsculas y minúsculas, y no puede coincidir con un comando integrado de Jack. Los títulos admiten hasta 120 bytes UTF-8. `kind` es `prompt` o `terminal`; el contenido admite hasta 20.000 bytes para prompts y 8.000 para terminal.
- Un prompt sustituye cada marcador `{{args}}` por los argumentos del usuario. El contenido de terminal no interpola argumentos.

## Personajes de la oficina 3D (`office`)

Un mod puede cambiar los personajes de la oficina 3D (solo modo Normal; en Light no tiene efecto):

```json
{
  "schemaVersion": 1,
  "id": "robots",
  "name": "Robots",
  "commands": [],
  "office": {
    "characters": [
      {"id": "ROBOT", "name": "Robot", "model": "robot.usdz", "thumbnail": "robot.png",
       "persona": {"about": "Robot, androide meticuloso de frases cortas.", "profile": "Eres Robot, un androide meticuloso que habla en frases cortas."}}
    ],
    "slots": {"REMY": "ROBOT"}
  }
}
```

- `characters`: un `id` nuevo se añade al selector de avatares; uno igual al de un personaje de serie (`REMY`, `CH31`, `GIRL`…) sustituye su modelo, miniatura, nombre y persona. `id`: de 1 a 32 bytes ASCII, mayúsculas, números y `_`, empezando por letra. `name`: hasta 40 bytes. `persona` es opcional: `about` hasta 300 bytes y `profile` hasta 4.000.
- `slots` (opcional): personaje por defecto de cada puesto (los ids de puesto están en `Resources/Office/Runtime/OfficeLayout.json`), mientras el usuario no elija otro. Si el personaje deja de estar disponible (mod desactivado o eliminado), el puesto vuelve al suyo de serie.
- Los archivos viven en `Packs/<id del paquete>/` (junto a `<id>.json`, p. ej. `Packs/robots/robot.usdz`). `model` es un `.usdz` (hasta 100 MB) y `thumbnail` un `.png` o `.jpg` (hasta 5 MB); ambos son rutas relativas de hasta 4 tramos (`a-z A-Z 0-9 . _ -`, sin empezar por punto), sin `..`, sin `/` inicial y sin symlinks. Jack los comprueba al activar el mod; un personaje con archivos inválidos se descarta y se muestra el error.
- **Requisito del modelo:** debe ser un personaje de Mixamo exportado con la misma línea de tiempo de animaciones que los de serie (los clips de `OfficeLayout.json`), por ejemplo con `scripts/office_add_character.py`, `scripts/office_export_blender.py` y `scripts/office-assets.sh`. Si el `.usdz` no carga, Jack usa el modelo de serie del puesto y muestra el error junto a los demás de personalización; nunca se cierra.
- Con varios mods activos, el último habilitado gana (igual que con los comandos): el mismo `id` de personaje y el mismo puesto en `slots`.

Los paquetes se validan antes de guardarse o activarse. Jack limita el tamaño antes de leer cada archivo, rechaza archivos que no sean regulares y no sigue symlinks ni abre FIFO. Una edición inválida conserva la última versión correcta en memoria y muestra el error; si se elimina el archivo, el mod desaparece.

Al activar los mods, Jack conserva su orden. Para cada campo de tema o distribución gana el último valor no omitido; para comandos con el mismo nombre gana el definido por el último mod habilitado. Desactivar y volver a activar un mod lo mueve al final de la prioridad.
