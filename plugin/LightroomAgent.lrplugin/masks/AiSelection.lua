local PluginLoader = require "PluginLoader"
local ImageFrame = PluginLoader.load "develop/ImageFrame"
local MaskTypes = PluginLoader.load "masks/MaskTypes"
local ObjectMask = PluginLoader.load "masks/ObjectMask"

local AiSelection = {}

local function ofType(typeName)
    return {
        label = MaskTypes.SPECS[typeName].label,
        noun = "the " .. typeName,
        maskNoun = "the " .. typeName .. " mask",
        component = function(operation) return MaskTypes.component(typeName, operation) end,
    }
end

local function ofObject(context, catalog, photo, box)
    local function map(frame) return ObjectMask.corners(frame, box) end
    local planned = map(ImageFrame.forPhoto(catalog, photo))
    local noun = "the object in the box"
    return {
        label = ObjectMask.LABEL,
        noun = noun,
        maskNoun = noun,
        component = function(operation)
            local frame = ImageFrame.confirmInGate(planned, photo, map)
            if frame.warning then context:warn(frame.warning) end
            return ObjectMask.component(planned, operation)
        end,
    }
end

function AiSelection.of(context, catalog, photo, args)
    if args.type == ObjectMask.NAME then return ofObject(context, catalog, photo, args.box) end
    return ofType(args.type)
end

return AiSelection
