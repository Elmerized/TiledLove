local TiledMap = {}
TiledMap.__index = TiledMap

local GID_MASK = 0x0FFFFFFF
local HORIZONTAL_FLIP = 0x80000000
local VERTICAL_FLIP = 0x40000000
local DIAGONAL_FLIP = 0x20000000
local json = require("json")

-- Module that lets us decode aseprite files
local aseprite = require("aseprite")

local function normalizePath(path)
    return path:gsub("\\", "/")
end

local function directoryOf(path)
    path = normalizePath(path)
    return path:match("^(.*)/[^/]*$") or ""
end

local function joinPath(directory, path)
    path = normalizePath(path)
    if path:sub(1, 1) == "/" or path:match("^%a:") then
        return path
    end

    local combined = directory == "" and path or directory .. "/" .. path
    local parts = {}
    for part in combined:gmatch("[^/]+") do
        if part == ".." then
            if #parts > 0 and parts[#parts] ~= ".." then
                parts[#parts] = nil
            else
                parts[#parts + 1] = part
            end
        elseif part ~= "." then
            parts[#parts + 1] = part
        end
    end
    return table.concat(parts, "/")
end

local function readFile(path)
    local contents, errorMessage = love.filesystem.read(path)
    if not contents then
        error("Could not read '" .. path .. "': " .. tostring(errorMessage), 3)
    end
    return contents
end

local function xmlAttributes(text)
    local attributes = {}
    for key, value in text:gmatch('([%w_]+)%s*=%s*"([^"]*)"') do
        attributes[key:lower()] = value
    end
    for key, value in text:gmatch("([%w_]+)%s*=%s*'([^']*)'") do
        attributes[key:lower()] = value
    end
    return attributes
end

local function decodeXml(text)
    return (text or "")
        :gsub("&amp;", "&")
        :gsub("&quot;", '"')
        :gsub("&apos;", "'")
        :gsub("&lt;", "<")
        :gsub("&gt;", ">")
end

local function parseProperties(body)
    local properties = {}
    for propertiesBody in body:gmatch("<properties>(.-)</properties>") do
        for tag in propertiesBody:gmatch("<property[^>]*/?>") do
            local attributes = xmlAttributes(tag)
            local name = decodeXml(attributes.name)
            if name ~= "" then
                local value = attributes.value
                if value == nil then
                    local propertyBody = propertiesBody:match(
                        "<property[^>]*name=\"" .. name:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
                            .. "\"[^>]*>(.-)</property>"
                    )
                    value = propertyBody
                end
                value = decodeXml(value or "")
                if attributes.type == "int" or attributes.type == "float" then
                    properties[name] = tonumber(value)
                elseif attributes.type == "bool" then
                    properties[name] = value == "true"
                else
                    properties[name] = value
                end
            end
        end
    end
    return properties
end

local function parseMapProperties(contents)
    local _, mapTagEnd = contents:find("<map[%s>][^>]*>")
    if not mapTagEnd then
        return {}
    end

    local depth = 0
    local position = mapTagEnd + 1
    while true do
        local tagStart = contents:find("<", position, true)
        if not tagStart then
            break
        end
        if contents:sub(tagStart, tagStart + 3) == "<!--" then
            local commentEnd = contents:find("-->", tagStart + 4, true)
            if not commentEnd then
                break
            end
            position = commentEnd + 3
        elseif contents:sub(tagStart, tagStart + 8) == "<![CDATA[" then
            local cdataEnd = contents:find("]]>", tagStart + 9, true)
            if not cdataEnd then
                break
            end
            position = cdataEnd + 3
        else
            local tagEnd = contents:find(">", tagStart, true)
            if not tagEnd then
                break
            end
            local tag = contents:sub(tagStart + 1, tagEnd - 1)
            if tag:sub(1, 1) == "?" or tag:sub(1, 1) == "!" then
                position = tagEnd + 1
            else
                local closing = tag:sub(1, 1) == "/"
                local name = tag:match("^/?([%w_:%-]+)")
                local selfClosing = tag:match("/%s*$") ~= nil
                if not closing and depth == 0 and name == "properties" then
                    local propertiesEnd = contents:find("</properties>", tagEnd + 1, true)
                    if not propertiesEnd then
                        error("Malformed TMX map properties.", 3)
                    end
                    return parseProperties(contents:sub(
                        tagStart,
                        propertiesEnd + #"</properties>" - 1
                    ))
                end
                if closing then
                    if depth == 0 then
                        break
                    end
                    depth = depth - 1
                elseif not selfClosing then
                    depth = depth + 1
                end
                position = tagEnd + 1
            end
        end
    end
    return {}
end

local function parseCsv(text)
    local data = {}
    for token in text:gmatch("[^,]+") do
        token = token:match("^%s*(.-)%s*$")
        if token ~= "" then
            local gid = tonumber(token)
            if not gid then
                error("TMX tile data contains an invalid global tile ID.", 3)
            end
            data[#data + 1] = gid
        end
    end
    return data
end

local function parseTmx(path)
    local contents = readFile(path)
    local mapTag = contents:match("<map([^>]*)>")
    if not mapTag then
        error("Invalid TMX file '" .. path .. "': missing <map>.", 3)
    end

    local mapAttributes = xmlAttributes(mapTag)
    local data = {
        orientation = mapAttributes.orientation,
        width = tonumber(mapAttributes.width),
        height = tonumber(mapAttributes.height),
        tilewidth = tonumber(mapAttributes.tilewidth),
        tileheight = tonumber(mapAttributes.tileheight),
        infinite = mapAttributes.infinite == "1",
        tilesets = {},
        layers = {},
        objectGroups = {},
        properties = parseMapProperties(contents),
    }

    local position = 1
    while true do
        local start = contents:find("<tileset", position, true)
        if not start then
            break
        end
        local tagEnd = contents:find(">", start, true)
        if not tagEnd then
            error("Malformed TMX tileset.", 3)
        end
        local tag = contents:sub(start + 8, tagEnd)
        local selfClosing = tag:match("/%s*>$")
        tag = tag:gsub("/%s*>$", ">")
        local attributes = xmlAttributes(tag)
        local tileset = {
            firstgid = tonumber(attributes.firstgid),
            source = attributes.source and decodeXml(attributes.source),
        }

        if not selfClosing then
            local closeStart = contents:find("</tileset>", tagEnd + 1, true)
            if not closeStart then
                error("Malformed TMX inline tileset.", 3)
            end
            local body = contents:sub(tagEnd + 1, closeStart - 1)
            local inlineAttributes = xmlAttributes(tag)
            local imageTag = body:match("<image([^>]*)/?>")
            tileset.name = decodeXml(inlineAttributes.name or "unnamed")
            tileset.tilewidth = tonumber(inlineAttributes.tilewidth)
            tileset.tileheight = tonumber(inlineAttributes.tileheight)
            tileset.tilecount = tonumber(inlineAttributes.tilecount)
            tileset.columns = tonumber(inlineAttributes.columns)
            tileset.margin = tonumber(inlineAttributes.margin) or 0
            tileset.spacing = tonumber(inlineAttributes.spacing) or 0
            tileset.properties = parseProperties(body)
            tileset.tileoffset = { x = 0, y = 0 }
            if imageTag then
                local imageAttributes = xmlAttributes(imageTag)
                tileset.image = decodeXml(imageAttributes.source)
            else
                tileset.tiles = {}
                for tileTag, tileBody in body:gmatch("<tile%s+([^>]*)>(.-)</tile>") do
                    local tileAttributes = xmlAttributes(tileTag)
                    local tileId = tonumber(tileAttributes.id)
                    local individualImage = tileBody:match("<image([^>]*)/?>")
                    if tileId and individualImage then
                        local imageAttributes = xmlAttributes(individualImage)
                        tileset.tiles[#tileset.tiles + 1] = {
                            id = tileId,
                            image = decodeXml(imageAttributes.source),
                            imagewidth = tonumber(imageAttributes.width),
                            imageheight = tonumber(imageAttributes.height),
                            properties = parseProperties(tileBody),
                        }
                    end
                end
            end
            position = closeStart + #"</tileset>"
        else
            position = tagEnd + 1
        end
        data.tilesets[#data.tilesets + 1] = tileset
    end

    for layerTag, layerBody in contents:gmatch("<layer([^>]*)>(.-)</layer>") do
        local attributes = xmlAttributes(layerTag)
        local dataTag, csv = layerBody:match("<data([^>]*)>(.-)</data>")
        if not dataTag then
            error("TMX tile layer '" .. (attributes.name or "unnamed") .. "' has no data.", 3)
        end
        local dataAttributes = xmlAttributes(dataTag)
        if dataAttributes.encoding ~= "csv" or dataAttributes.compression then
            error("Tile layer '" .. (attributes.name or "unnamed") .. "' must use uncompressed CSV.", 3)
        end
        data.layers[#data.layers + 1] = {
            type = "tilelayer",
            name = decodeXml(attributes.name or "unnamed"),
            visible = attributes.visible ~= "0",
            opacity = tonumber(attributes.opacity) or 1,
            offsetx = tonumber(attributes.offsetx) or 0,
            offsety = tonumber(attributes.offsety) or 0,
            x = tonumber(attributes.x) or 0,
            y = tonumber(attributes.y) or 0,
            width = tonumber(attributes.width) or data.width,
            height = tonumber(attributes.height) or data.height,
            data = parseCsv(csv),
            properties = parseProperties(layerBody),
        }
    end

    for groupTag, groupBody in contents:gmatch("<objectgroup([^>]*)>(.-)</objectgroup>") do
        local attributes = xmlAttributes(groupTag)
        local name = decodeXml(attributes.name or "unnamed")
        local objects = {}
        local offsetX = tonumber(attributes.offsetx) or 0
        local offsetY = tonumber(attributes.offsety) or 0
        local position = 1
        while true do
            local start = groupBody:find("<object", position, true)
            if not start then
                break
            end
            local tagEnd = groupBody:find(">", start, true)
            if not tagEnd then
                error("Malformed TMX object group '" .. name .. "'.", 3)
            end
            local tag = groupBody:sub(start + 7, tagEnd)
            local selfClosing = tag:match("/%s*>$")
            tag = tag:gsub("/%s*>$", ">")
            local objectAttributes = xmlAttributes(tag)
            local objectBody = ""
            if selfClosing then
                position = tagEnd + 1
            else
                local closeStart = groupBody:find("</object>", tagEnd + 1, true)
                if not closeStart then
                    error("Malformed TMX object in group '" .. name .. "'.", 3)
                end
                objectBody = groupBody:sub(tagEnd + 1, closeStart - 1)
                position = closeStart + #"</object>"
            end
            objects[#objects + 1] = {
                id = tonumber(objectAttributes.id),
                name = decodeXml(objectAttributes.name or ""),
                type = decodeXml(objectAttributes.class or objectAttributes.type or ""),
                x = (tonumber(objectAttributes.x) or 0) + offsetX,
                y = (tonumber(objectAttributes.y) or 0) + offsetY,
                width = tonumber(objectAttributes.width) or 0,
                height = tonumber(objectAttributes.height) or 0,
                rotation = tonumber(objectAttributes.rotation) or 0,
                point = objectBody:find("<point", 1, true) ~= nil,
                ellipse = objectBody:find("<ellipse", 1, true) ~= nil,
                properties = parseProperties(objectBody),
            }
        end
        data.objectGroups[name] = objects
    end

    return data
end

local function readJson(path)
    local ok, data = pcall(json.decode, readFile(path))
    if not ok then
        error("Invalid Tiled JSON '" .. path .. "': " .. tostring(data), 3)
    end
    return data
end

local function normalizeProperties(properties)
    local normalized = {}
    if type(properties) == "table" then
        for name, value in pairs(properties) do
            if type(name) == "string" then
                normalized[name] = value
            end
        end
    end
    for _, property in ipairs(properties or {}) do
        local name = property.name
        if name then
            local value = property.value
            if property.type == "int" or property.type == "float" then
                value = tonumber(value)
            elseif property.type == "bool" then
                value = value == true or value == "true"
            elseif value == nil then
                value = property.default
            end
            normalized[name] = value
        end
    end
    return normalized
end

local function loadImage(path)
    local extension = path:lower()
    if extension:match("%.ase$") or extension:match("%.aseprite$") then
        -- Load aseprite files as images
        return love.graphics.newImage(aseprite.load(path))
    end
    return love.graphics.newImage(path)
end

local function loadTileset(reference, mapDirectory)
    local tileset = reference
    local tilesetDirectory = mapDirectory

    if reference.source then
        local sourcePath = joinPath(mapDirectory, reference.source)
        local source = readFile(sourcePath)
        if sourcePath:lower():match("%.tsj$") then
            local ok, result = pcall(json.decode, source)
            if not ok then
                error("Invalid Tiled tileset '" .. sourcePath .. "': " .. tostring(result), 3)
            end
            tileset = result
        elseif sourcePath:lower():match("%.tsx$") then
            local rootTag = source:match("<tileset([^>]*)>")
            if not rootTag then
                error("Invalid Tiled tileset '" .. sourcePath .. "'.", 3)
            end
            local root = xmlAttributes(rootTag)
            tileset = {
                name = decodeXml(root.name or "unnamed"),
                tilewidth = tonumber(root.tilewidth),
                tileheight = tonumber(root.tileheight),
                tilecount = tonumber(root.tilecount),
                columns = tonumber(root.columns),
                margin = tonumber(root.margin) or 0,
                spacing = tonumber(root.spacing) or 0,
                properties = parseProperties(source),
            }

            local offsetTag = source:match("<tileoffset([^>]*)/?>")
            local offset = offsetTag and xmlAttributes(offsetTag) or {}
            tileset.tileoffset = {
                x = tonumber(offset.x) or 0,
                y = tonumber(offset.y) or 0,
            }

            local imageTag = source:match("<image([^>]*)/?>")
            if imageTag then
                local imageAttributes = xmlAttributes(imageTag)
                tileset.image = decodeXml(imageAttributes.source)
            else
                tileset.tiles = {}
                for tileTag, tileBody in source:gmatch("<tile%s+([^>]*)>(.-)</tile>") do
                    local tileAttributes = xmlAttributes(tileTag)
                    local individualImage = tileBody:match("<image([^>]*)/?>")
                    if individualImage then
                        local imageAttributes = xmlAttributes(individualImage)
                        tileset.tiles[#tileset.tiles + 1] = {
                            id = tonumber(tileAttributes.id),
                            image = decodeXml(imageAttributes.source),
                            imagewidth = tonumber(imageAttributes.width),
                            imageheight = tonumber(imageAttributes.height),
                            properties = parseProperties(tileBody),
                        }
                    end
                end
            end
        else
            error("Unsupported Tiled tileset format '" .. reference.source .. "'.", 3)
        end
        tilesetDirectory = directoryOf(sourcePath)
    end

    local tileWidth = tileset.tilewidth
    local tileHeight = tileset.tileheight
    if not tileWidth or not tileHeight or tileWidth < 1 or tileHeight < 1 then
        error("Tileset '" .. (tileset.name or "unnamed") .. "' has invalid tile dimensions.", 3)
    end

    local margin = tileset.margin or 0
    local spacing = tileset.spacing or 0
    local image
    local tileImages = {}
    local tileProperties = {}

    if tileset.tiles then
        for _, tile in ipairs(tileset.tiles) do
            if tile.properties then
                tileProperties[tile.id] = normalizeProperties(tile.properties)
            end
        end
    end

    if tileset.image then
        image = loadImage(joinPath(tilesetDirectory, tileset.image))
    end
    if tileset.tiles then
        for _, tile in ipairs(tileset.tiles) do
            if tile.image then
                local tileImage = loadImage(joinPath(tilesetDirectory, tile.image))
                tileImages[tile.id] = {
                    image = tileImage,
                    width = tile.imagewidth or tileImage:getWidth(),
                    height = tile.imageheight or tileImage:getHeight(),
                    properties = tile.properties or {},
                }
            end
        end
    end
    if not image and not next(tileImages) then
        error("Tileset '" .. (tileset.name or "unnamed") .. "' has no usable images.", 3)
    end

    local columns = tileset.columns or 0
    if image and columns == 0 then
        columns = math.floor((image:getWidth() - margin * 2 + spacing) / (tileWidth + spacing))
    end
    if image and columns < 1 then
        error("Tileset '" .. (tileset.name or "unnamed") .. "' has no tile columns.", 3)
    end

    local maxTileWidth = tileWidth
    local maxTileHeight = tileHeight
    for _, tile in pairs(tileImages) do
        maxTileWidth = math.max(maxTileWidth, tile.width)
        maxTileHeight = math.max(maxTileHeight, tile.height)
    end

    return {
        firstgid = reference.firstgid,
        name = tileset.name or "unnamed",
        image = image,
        tileWidth = tileWidth,
        tileHeight = tileHeight,
        tileCount = tileset.tilecount or (columns * math.max(
            1,
            image and math.floor((image:getHeight() - margin * 2 + spacing) / (tileHeight + spacing)) or 1
        )),
        margin = margin,
        spacing = spacing,
        columns = columns,
        maxTileWidth = maxTileWidth,
        maxTileHeight = maxTileHeight,
        offsetX = tileset.tileoffset and tileset.tileoffset.x or 0,
        offsetY = tileset.tileoffset and tileset.tileoffset.y or 0,
        tileImages = tileImages,
        tileProperties = tileProperties,
        quads = {},
        properties = normalizeProperties(tileset.properties),
    }
end

function TiledMap.load(path)
    local data
    if path:lower():match("%.tmx$") then
        data = parseTmx(path)
    elseif path:lower():match("%.json$") then
        data = readJson(path)
    else
        error("Unsupported Tiled map format '" .. path .. "'.", 2)
    end

    if type(data) ~= "table" or data.orientation ~= "orthogonal" then
        error("Only orthogonal Tiled maps are supported.", 2)
    end
    if data.infinite then
        error("Infinite Tiled maps are not supported.", 2)
    end
    if not data.width or not data.height or not data.tilewidth or not data.tileheight then
        error("Tiled map is missing dimensions or tile size.", 2)
    end

    local objectGroups = data.objectGroups or {}
    for _, layer in ipairs(data.layers or {}) do
        if layer.type == "objectgroup" then
            local objects = {}
            for _, object in ipairs(layer.objects or {}) do
                objects[#objects + 1] = {
                    id = object.id,
                    name = object.name or "",
                    type = object.class or object.type or "",
                    x = (object.x or 0) + (layer.offsetx or 0),
                    y = (object.y or 0) + (layer.offsety or 0),
                    width = object.width or 0,
                    height = object.height or 0,
                    rotation = object.rotation or 0,
                    point = object.point == true,
                    ellipse = object.ellipse == true,
                    properties = normalizeProperties(object.properties),
                }
            end
            objectGroups[layer.name or "unnamed"] = objects
        end
    end

    local self = setmetatable({
        width = data.width,
        height = data.height,
        tileWidth = data.tilewidth,
        tileHeight = data.tileheight,
        properties = normalizeProperties(data.properties),
        tilesets = {},
        layers = {},
        objectGroups = objectGroups,
        collisionObjects = {},
    }, TiledMap)

    local mapDirectory = directoryOf(path)
    for _, reference in ipairs(data.tilesets or {}) do
        self.tilesets[#self.tilesets + 1] = loadTileset(reference, mapDirectory)
    end
    table.sort(self.tilesets, function(a, b)
        return a.firstgid < b.firstgid
    end)

    for _, layer in ipairs(data.layers or {}) do
        if layer.type ~= "objectgroup" and layer.type ~= "imagelayer" then
            if layer.encoding and layer.encoding ~= "none" then
                error("Tile layer '" .. (layer.name or "unnamed")
                    .. "' must use a JSON tile array or uncompressed TMX CSV.", 3)
            end
            if layer.compression then
                error("Compressed Tiled tile data is not supported.", 3)
            end
            local record = {
                name = layer.name or "unnamed",
                visible = layer.visible ~= false,
                opacity = layer.opacity or 1,
                offsetX = (layer.offsetx or 0) + (layer.x or 0) * self.tileWidth,
                offsetY = (layer.offsety or 0) + (layer.y or 0) * self.tileHeight,
                width = layer.width or self.width,
                height = layer.height or self.height,
                data = layer.data,
                properties = normalizeProperties(layer.properties),
            }
            if type(record.data) ~= "table" then
                error("Tile layer '" .. record.name .. "' is missing tile data.", 3)
            end
            if #record.data ~= record.width * record.height then
                error("Tile layer '" .. record.name .. "' has an unexpected size.", 3)
            end
            self.layers[#self.layers + 1] = record


            -- Special layers, you are able to add more.
            local lowerName = record.name:lower()
            if lowerName == "walkable" then
                self.walkableLayer = record
            elseif lowerName == "collision" then
                self.collisionLayer = record
            end
        end
    end

    for groupName, objects in pairs(self.objectGroups) do
        if groupName:lower() == "collision" then
            for _, object in ipairs(objects) do
                self.collisionObjects[#self.collisionObjects + 1] = object
            end
        end
    end
    return self
end

function TiledMap:getPixelWidth()
    return self.width * self.tileWidth
end

function TiledMap:getPixelHeight()
    return self.height * self.tileHeight
end

function TiledMap:getObjects(groupName)
    return self.objectGroups[groupName] or {}
end

function TiledMap:getLayer(name)
    for _, layer in ipairs(self.layers) do
        if layer.name == name then
            return layer
        end
    end
end

function TiledMap:getTileset(gid)
    local cleanGid = gid % (GID_MASK + 1)
    for index = #self.tilesets, 1, -1 do
        local tileset = self.tilesets[index]
        if cleanGid >= tileset.firstgid then
            return tileset, cleanGid - tileset.firstgid
        end
    end
end

function TiledMap:isTileSolid(gid)
    if gid == 0 then
        return false
    end
    local cleanGid = gid % (GID_MASK + 1)
    local tileset, tileId = self:getTileset(cleanGid)
    if not tileset then
        return false
    end
    local tileImage = tileset.tileImages[tileId]
    if tileImage and tileImage.properties.collides == true then
        return true
    end
    if tileset.tileProperties[tileId]
        and tileset.tileProperties[tileId].collides == true then
        return true
    end
    return tileset.properties.collides == true
end

local function rectanglesOverlap(ax, ay, aw, ah, bx, by, bw, bh)
    return ax < bx + bw and ax + aw > bx
        and ay < by + bh and ay + ah > by
end

function TiledMap:canOccupy(x, y, width, height)
    if x < 0 or y < 0
        or x + width > self:getPixelWidth()
        or y + height > self:getPixelHeight() then
        return false
    end

    for _, object in ipairs(self.collisionObjects) do
        if rectanglesOverlap(
            x, y, width, height,
            object.x, object.y, object.width, object.height
        ) then
            return false
        end
    end

    local firstX = math.floor(x / self.tileWidth)
    local firstY = math.floor(y / self.tileHeight)
    local lastX = math.floor((x + width - 1e-6) / self.tileWidth)
    local lastY = math.floor((y + height - 1e-6) / self.tileHeight)

    for tileY = firstY, lastY do
        for tileX = firstX, lastX do
            local index = tileY * self.width + tileX + 1
            if self.walkableLayer
                and (self.walkableLayer.data[index] or 0) == 0 then
                return false
            end
            if self.collisionLayer
                and (self.collisionLayer.data[index] or 0) ~= 0 then
                return false
            end

            for _, layer in ipairs(self.layers) do
                if layer ~= self.walkableLayer and layer ~= self.collisionLayer
                    and layer.properties.collides == true then
                    local layerIndex = tileY * layer.width + tileX + 1
                    if (layer.data[layerIndex] or 0) ~= 0 then
                        return false
                    end
                end
                if layer.properties.collides ~= true then
                    local gid = layer.data[tileY * layer.width + tileX + 1] or 0
                    if self:isTileSolid(gid) then
                        return false
                    end
                end
            end
        end
    end
    return true
end

local function getTileDrawable(tileset, tileId)
    local tileImage = tileset.tileImages[tileId]
    if tileImage then
        return tileImage.image, nil, tileImage.width, tileImage.height
    end
    if not tileset.image then
        error("Tile " .. tileId .. " in '" .. tileset.name .. "' has no image.", 3)
    end
    if not tileset.quads[tileId] then
        local x = tileset.margin
            + (tileId % tileset.columns) * (tileset.tileWidth + tileset.spacing)
        local y = tileset.margin
            + math.floor(tileId / tileset.columns)
                * (tileset.tileHeight + tileset.spacing)
        tileset.quads[tileId] = love.graphics.newQuad(
            x,
            y,
            tileset.tileWidth,
            tileset.tileHeight,
            tileset.image:getDimensions()
        )
    end
    return tileset.image, tileset.quads[tileId],
        tileset.tileWidth, tileset.tileHeight
end

local function drawTile(tileset, tileId, gid, cellX, cellY)
    local image, quad, tileWidth, tileHeight = getTileDrawable(tileset, tileId)
    local horizontal = gid ~= nil and math.floor(gid / HORIZONTAL_FLIP) % 2 == 1
    local vertical = gid ~= nil and math.floor(gid / VERTICAL_FLIP) % 2 == 1
    local diagonal = gid ~= nil and math.floor(gid / DIAGONAL_FLIP) % 2 == 1
    local scaleX = horizontal and -1 or 1
    local scaleY = vertical and -1 or 1
    local rotation = 0

    if diagonal then
        rotation = vertical and -math.pi / 2 or math.pi / 2
        scaleY = -scaleX
        scaleX = 1
    end

    local x = cellX + tileset.offsetX
    local y = cellY + tileset.offsetY
    love.graphics.push()
    love.graphics.translate(x + tileWidth / 2, y + tileHeight / 2)
    love.graphics.rotate(rotation)
    love.graphics.scale(scaleX, scaleY)
    if quad then
        love.graphics.draw(image, quad, -tileWidth / 2, -tileHeight / 2)
    else
        love.graphics.draw(image, -tileWidth / 2, -tileHeight / 2)
    end
    love.graphics.pop()
end

function TiledMap:draw(viewport)
    local viewX = viewport and viewport.x or 0
    local viewY = viewport and viewport.y or 0
    local viewWidth = viewport and viewport.width or self:getPixelWidth()
    local viewHeight = viewport and viewport.height or self:getPixelHeight()

    love.graphics.push("all")
    for _, layer in ipairs(self.layers) do
        if layer.visible and layer.opacity > 0 then
            love.graphics.setColor(1, 1, 1, layer.opacity)
            local left = math.max(0, math.floor((viewX - layer.offsetX) / self.tileWidth) - 1)
            local top = math.max(0, math.floor((viewY - layer.offsetY) / self.tileHeight) - 1)
            local right = math.min(
                layer.width - 1,
                math.ceil((viewX + viewWidth - layer.offsetX) / self.tileWidth)
            )
            local bottom = math.min(
                layer.height - 1,
                math.ceil((viewY + viewHeight - layer.offsetY) / self.tileHeight)
            )

            for tileY = top, bottom do
                for tileX = left, right do
                    local gid = layer.data[tileY * layer.width + tileX + 1] or 0
                    if gid ~= 0 then
                        local cleanGid = gid % (GID_MASK + 1)
                        local tileset, tileId = self:getTileset(cleanGid)
                        if not tileset then
                            error("Map contains an unknown tile ID.", 2)
                        end
                        drawTile(
                            tileset,
                            tileId,
                            gid,
                            tileX * self.tileWidth + layer.offsetX,
                            tileY * self.tileHeight + layer.offsetY
                        )
                    end
                end
            end
        end
    end
    love.graphics.pop()
end

return TiledMap
