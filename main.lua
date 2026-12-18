-- This is an example of how to use the TiledMap module to load and render a Tiled map in LÖVE.

local TiledMap = require("tiled_map")

local map
local camera = { x = 0, y = 0 }
local cameraSpeed = 180

function love.load()

    -- Load the map from a .tmx file
    map = TiledMap.load("ExampleMap.tmx")

    -- Setting the default filter to "nearest" ensures that pixel art is rendered without blurring.
    love.graphics.setDefaultFilter("nearest", "nearest")
end

function love.update(dt)
    -- Lets us move the camera around the map using arrow keys
    local moveX = 0
    local moveY = 0
    if love.keyboard.isDown("left") then
        moveX = moveX - 1
    end
    if love.keyboard.isDown("right") then
        moveX = moveX + 1
    end
    if love.keyboard.isDown("up") then
        moveY = moveY - 1
    end
    if love.keyboard.isDown("down") then
        moveY = moveY + 1
    end

    local windowWidth, windowHeight = love.graphics.getDimensions()
    local maxX = math.max(0, map:getPixelWidth() - windowWidth)
    local maxY = math.max(0, map:getPixelHeight() - windowHeight)
    camera.x = math.max(0, math.min(maxX, camera.x + moveX * cameraSpeed * dt))
    camera.y = math.max(0, math.min(maxY, camera.y + moveY * cameraSpeed * dt))
end

function love.draw()
    local windowWidth, windowHeight = love.graphics.getDimensions()
    love.graphics.push()
    love.graphics.translate(-camera.x, -camera.y)
    map:draw({
        x = camera.x,
        y = camera.y,
        width = windowWidth,
        height = windowHeight,
    })
    love.graphics.pop()
end
