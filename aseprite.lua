local Aseprite = {}

local FILE_MAGIC = 0xA5E0
local FRAME_MAGIC = 0xF1FA

local function invalid(path, message)
    error("Could not load Aseprite file '" .. path .. "': " .. message, 3)
end

function Aseprite.load(path)
    local data, readError = love.filesystem.read(path)
    if not data then
        error("Could not read Aseprite file '" .. path .. "': " .. tostring(readError), 2)
    end

    local function readByte(position)
        local value = data:byte(position)
        if not value then
            invalid(path, "unexpected end of file")
        end
        return value
    end

    local function readWord(position)
        return readByte(position) + readByte(position + 1) * 0x100
    end

    local function readSignedWord(position)
        local value = readWord(position)
        return value >= 0x8000 and value - 0x10000 or value
    end

    local function readDword(position)
        return readWord(position) + readWord(position + 2) * 0x10000
    end

    if #data < 144 or readDword(1) ~= #data or readWord(5) ~= FILE_MAGIC then
        invalid(path, "invalid file header")
    end

    local frameCount = readWord(7)
    local width = readWord(9)
    local height = readWord(11)
    local depth = readWord(13)
    if frameCount < 1 or width < 1 or height < 1 then
        invalid(path, "file has no frames or image dimensions")
    end
    if depth ~= 32 then
        invalid(path, "only 32-bit RGBA images are supported")
    end

    local frameStart = 129
    local frameSize = readDword(frameStart)
    local frameEnd = frameStart + frameSize
    if readWord(frameStart + 4) ~= FRAME_MAGIC or frameEnd - 1 > #data then
        invalid(path, "invalid first frame")
    end

    local chunkCount = readDword(frameStart + 12)
    if chunkCount == 0 then
        chunkCount = readWord(frameStart + 6)
    end

    local layers = {}
    local cels = {}
    local chunkPosition = frameStart + 16
    for _ = 1, chunkCount do
        local chunkSize = readDword(chunkPosition)
        local chunkType = readWord(chunkPosition + 4)
        local chunkEnd = chunkPosition + chunkSize
        if chunkSize < 6 or chunkEnd > frameEnd then
            invalid(path, "invalid frame chunk")
        end

        local payload = chunkPosition + 6
        if chunkType == 0x2004 then
            local layerType = readWord(payload + 2)
            layers[#layers + 1] = {
                visible = readWord(payload) % 2 == 1,
                type = layerType,
                blendMode = readWord(payload + 10),
                opacity = readByte(payload + 12),
            }
        elseif chunkType == 0x2005 then
            local celType = readWord(payload + 7)
            local cel = {
                layer = readWord(payload),
                x = readSignedWord(payload + 2),
                y = readSignedWord(payload + 4),
                opacity = readByte(payload + 6),
                type = celType,
            }
            if celType == 0 or celType == 2 then
                cel.width = readWord(payload + 16)
                cel.height = readWord(payload + 18)
                local pixelData = data:sub(payload + 20, chunkEnd - 1)
                if celType == 2 then
                    pixelData = love.data.decompress("string", "zlib", pixelData)
                end
                if #pixelData ~= cel.width * cel.height * 4 then
                    invalid(path, "cel pixel data has an unexpected size")
                end
                cel.pixels = pixelData
            end
            cels[#cels + 1] = cel
        end
        chunkPosition = chunkEnd
    end

    if chunkPosition ~= frameEnd then
        invalid(path, "first frame chunk count does not match its size")
    end

    for _, cel in ipairs(cels) do
        if not layers[cel.layer + 1] then
            invalid(path, "cel references an unknown layer")
        end
    end

    local imageData = love.image.newImageData(width, height, "rgba8")
    for layerIndex, layer in ipairs(layers) do
        if layer.visible then
            if layer.type ~= 0 then
                invalid(path, "only normal layers are supported")
            end
            if layer.blendMode ~= 0 then
                invalid(path, "only normal layer blending is supported")
            end

            for _, cel in ipairs(cels) do
                if cel.layer == layerIndex - 1 then
                    if cel.type ~= 0 and cel.type ~= 2 then
                        invalid(path, "linked or tilemap cels are not supported")
                    end

                    local opacity = cel.opacity / 255 * layer.opacity / 255
                    for y = 0, cel.height - 1 do
                        local imageY = cel.y + y
                        if imageY >= 0 and imageY < height then
                            for x = 0, cel.width - 1 do
                                local imageX = cel.x + x
                                if imageX >= 0 and imageX < width then
                                    local offset = (y * cel.width + x) * 4 + 1
                                    local sourceAlpha = cel.pixels:byte(offset + 3) / 255 * opacity
                                    if sourceAlpha > 0 then
                                        local sourceRed = cel.pixels:byte(offset) / 255
                                        local sourceGreen = cel.pixels:byte(offset + 1) / 255
                                        local sourceBlue = cel.pixels:byte(offset + 2) / 255
                                        local destRed, destGreen, destBlue, destAlpha =
                                            imageData:getPixel(imageX, imageY)
                                        local outputAlpha = sourceAlpha
                                            + destAlpha * (1 - sourceAlpha)
                                        local outputRed = (
                                            sourceRed * sourceAlpha
                                                + destRed * destAlpha * (1 - sourceAlpha)
                                        ) / outputAlpha
                                        local outputGreen = (
                                            sourceGreen * sourceAlpha
                                                + destGreen * destAlpha * (1 - sourceAlpha)
                                        ) / outputAlpha
                                        local outputBlue = (
                                            sourceBlue * sourceAlpha
                                                + destBlue * destAlpha * (1 - sourceAlpha)
                                        ) / outputAlpha
                                        imageData:setPixel(
                                            imageX,
                                            imageY,
                                            outputRed,
                                            outputGreen,
                                            outputBlue,
                                            outputAlpha
                                        )
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    return imageData
end

return Aseprite
