# TiledLove

TiledLove is a small, dependency-free LÖVE library for loading, drawing, and
querying finite orthogonal maps exported by [Tiled](https://www.mapeditor.org/).

## Install

Copy `tiled_map.lua`, `json.lua`, and `aseprite.lua` into the same directory in
your game's source tree. No additional Lua packages are required. Keep map
files and tileset images in the game's LÖVE filesystem (for example, in the
project directory or save directory).

## Run the example game

Run `love .` from this directory. The game loads `ExampleMap.tmx`; use the
arrow keys to pan around the map and Escape to quit. The example uses
`main.lua`, `conf.lua`, and the included map and tileset files.

```lua
local TiledMap = require("tiled_map")
local map

function love.load()
    map = TiledMap.load("yourMap.tmx")
end

function love.draw()
    map:draw()
end
```

For a moving camera, pass its visible world-space rectangle to `draw` to
avoid drawing off-screen tiles, and apply the camera transform yourself:

```lua
function love.draw()
    local cameraX, cameraY = 128, 64
    local width, height = love.graphics.getDimensions()

    love.graphics.push()
    love.graphics.translate(-cameraX, -cameraY)
    map:draw({
        x = cameraX,
        y = cameraY,
        width = width,
        height = height,
    })
    love.graphics.pop()
end
```

## API

- `TiledMap.load(path)` loads a `.tmx` or `.json` file and returns a map.
- `map:draw(viewport)` draws visible tile layers. `viewport` is optional and
  has `x`, `y`, `width`, and `height` fields in map/world pixels.
- `map:getPixelWidth()` / `map:getPixelHeight()` return the map's pixel size.
- `map:getLayer(name)` returns a tile layer by name, or `nil`.
- `map:getObjects(groupName)` returns the objects in a named object group.
- `map:getTileset(gid)` returns the tileset and local tile ID for a global tile
  ID, or `nil` if no tileset matches.
- `map:isTileSolid(gid)` checks the tile's `collides` property.
- `map:canOccupy(x, y, width, height)` checks whether a rectangle fits in the
  map and avoids blocked tiles and collision objects.

The standalone Aseprite reader can also be used directly:

```lua
local aseprite = require("aseprite")
local imageData = aseprite.load("sprites/hero.aseprite")
local image = love.graphics.newImage(imageData)
```

It reads the first frame of 32-bit RGBA files with normal layers and raw or
compressed cels. Animated-frame playback, linked cels, layer groups, and
non-normal blend modes are not supported.

Map and layer properties are available as `map.properties` and
`layer.properties`. Collision queries also recognize a tile layer named
`walkable` (empty cells block movement), a layer named `collision` (non-empty
cells block movement), collision object groups named `collision`, and a
boolean `collides` property on tiles, tilesets, or layers. Collision objects
are tested using their rectangular bounds.

## Supported Tiled data

- Finite, orthogonal maps.
- TMX maps with uncompressed CSV tile data, or JSON maps with tile data arrays.
- Embedded tilesets and external TSX/TSJ tilesets, using atlas images or
  individual tile images.
- Aseprite images as tileset images, using the first frame.
- Tile and object properties, tile-layer offsets, and Tiled tile flip flags.

Infinite maps, compressed or base64 tile data, and non-orthogonal maps are not
supported. Call `TiledMap.load` after LÖVE's graphics module is available,
typically from `love.load`.

## Library design reference

The API follows the small `require`-and-load usage pattern used
by [Simple Tiled Implementation](https://github.com/karai17/Simple-Tiled-Implementation),
a LÖVE Tiled-map library. This project has its own focused format support and
does not depend on STI.
