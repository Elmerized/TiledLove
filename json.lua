local JSON_NULL = {}
local JSON_ESCAPES = {
    ['"'] = '"',
    ["\\"] = "\\",
    ["/"] = "/",
    b = "\b",
    f = "\f",
    n = "\n",
    r = "\r",
    t = "\t",
}

local function decodeJson(text)
    local position = 1
    local length = #text

    local function fail(message)
        error("Invalid JSON at byte " .. position .. ": " .. message, 0)
    end

    local function skipWhitespace()
        while position <= length and text:sub(position, position):match("[ \t\r\n]") do
            position = position + 1
        end
    end

    local function encodeUtf8(codepoint)
        if codepoint <= 0x7F then
            return string.char(codepoint)
        elseif codepoint <= 0x7FF then
            return string.char(
                0xC0 + math.floor(codepoint / 0x40),
                0x80 + codepoint % 0x40
            )
        elseif codepoint <= 0xFFFF then
            return string.char(
                0xE0 + math.floor(codepoint / 0x1000),
                0x80 + math.floor(codepoint / 0x40) % 0x40,
                0x80 + codepoint % 0x40
            )
        end
        return string.char(
            0xF0 + math.floor(codepoint / 0x40000),
            0x80 + math.floor(codepoint / 0x1000) % 0x40,
            0x80 + math.floor(codepoint / 0x40) % 0x40,
            0x80 + codepoint % 0x40
        )
    end

    local function readHexCodepoint()
        local hex = text:sub(position, position + 3)
        if #hex ~= 4 or hex:find("[^%da-fA-F]") then
            fail("expected four hexadecimal digits")
        end
        position = position + 4
        return tonumber(hex, 16)
    end

    local function parseString()
        position = position + 1
        local parts = {}
        local start = position
        while position <= length do
            local character = text:sub(position, position)
            if character == '"' then
                parts[#parts + 1] = text:sub(start, position - 1)
                position = position + 1
                return table.concat(parts)
            elseif character == "\\" then
                parts[#parts + 1] = text:sub(start, position - 1)
                position = position + 1
                local escape = text:sub(position, position)
                if JSON_ESCAPES[escape] then
                    parts[#parts + 1] = JSON_ESCAPES[escape]
                    position = position + 1
                elseif escape == "u" then
                    position = position + 1
                    local codepoint = readHexCodepoint()
                    if codepoint >= 0xD800 and codepoint <= 0xDBFF then
                        if text:sub(position, position + 1) ~= "\\u" then
                            fail("missing low surrogate")
                        end
                        position = position + 2
                        local low = readHexCodepoint()
                        if low < 0xDC00 or low > 0xDFFF then
                            fail("invalid low surrogate")
                        end
                        codepoint = 0x10000
                            + (codepoint - 0xD800) * 0x400 + low - 0xDC00
                    elseif codepoint >= 0xDC00 and codepoint <= 0xDFFF then
                        fail("unexpected low surrogate")
                    end
                    parts[#parts + 1] = encodeUtf8(codepoint)
                else
                    fail("invalid string escape")
                end
                start = position
            elseif character:byte() < 0x20 then
                fail("unescaped control character in string")
            else
                position = position + 1
            end
        end
        fail("unterminated string")
    end

    local parseValue
    local function parseArray()
        position = position + 1
        skipWhitespace()
        local values = {}
        if text:sub(position, position) == "]" then
            position = position + 1
            return values
        end
        while true do
            values[#values + 1] = parseValue()
            skipWhitespace()
            local delimiter = text:sub(position, position)
            if delimiter == "]" then
                position = position + 1
                return values
            elseif delimiter ~= "," then
                fail("expected ',' or ']'")
            end
            position = position + 1
            skipWhitespace()
        end
    end

    local function parseObject()
        position = position + 1
        skipWhitespace()
        local values = {}
        if text:sub(position, position) == "}" then
            position = position + 1
            return values
        end
        while true do
            if text:sub(position, position) ~= '"' then
                fail("expected an object key")
            end
            local key = parseString()
            skipWhitespace()
            if text:sub(position, position) ~= ":" then
                fail("expected ':'")
            end
            position = position + 1
            skipWhitespace()
            values[key] = parseValue()
            skipWhitespace()
            local delimiter = text:sub(position, position)
            if delimiter == "}" then
                position = position + 1
                return values
            elseif delimiter ~= "," then
                fail("expected ',' or '}'")
            end
            position = position + 1
            skipWhitespace()
        end
    end

    local function parseNumber()
        local start = position
        if text:sub(position, position) == "-" then
            position = position + 1
        end
        local firstDigit = text:sub(position, position)
        if firstDigit == "0" then
            position = position + 1
            if text:sub(position, position):match("%d") then
                fail("leading zero in number")
            end
        elseif firstDigit:match("[1-9]") then
            repeat
                position = position + 1
            until not text:sub(position, position):match("%d")
        else
            fail("invalid number")
        end
        if text:sub(position, position) == "." then
            position = position + 1
            if not text:sub(position, position):match("%d") then
                fail("expected a digit after decimal point")
            end
            repeat
                position = position + 1
            until not text:sub(position, position):match("%d")
        end
        local exponent = text:sub(position, position)
        if exponent == "e" or exponent == "E" then
            position = position + 1
            local sign = text:sub(position, position)
            if sign == "+" or sign == "-" then
                position = position + 1
            end
            if not text:sub(position, position):match("%d") then
                fail("expected a digit in exponent")
            end
            repeat
                position = position + 1
            until not text:sub(position, position):match("%d")
        end
        local number = tonumber(text:sub(start, position - 1))
        if not number or number ~= number or number == math.huge then
            fail("number is outside the supported range")
        end
        return number
    end

    parseValue = function()
        skipWhitespace()
        local character = text:sub(position, position)
        if character == '"' then
            return parseString()
        elseif character == "{" then
            return parseObject()
        elseif character == "[" then
            return parseArray()
        elseif character == "-" or character:match("%d") then
            return parseNumber()
        elseif text:sub(position, position + 3) == "true" then
            position = position + 4
            return true
        elseif text:sub(position, position + 4) == "false" then
            position = position + 5
            return false
        elseif text:sub(position, position + 3) == "null" then
            position = position + 4
            return JSON_NULL
        end
        fail("unexpected value")
    end

    local value = parseValue()
    skipWhitespace()
    if position <= length then
        fail("unexpected trailing data")
    end
    return value
end

return {
    decode = decodeJson,
    null = JSON_NULL,
}
