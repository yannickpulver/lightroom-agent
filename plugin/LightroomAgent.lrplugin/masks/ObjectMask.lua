local PluginLoader = require "PluginLoader"
local AIMaskData = PluginLoader.load "masks/AIMaskData"
local Contract = PluginLoader.load "Contract"
local MaskTypes = PluginLoader.load "masks/MaskTypes"

local ObjectMask = { NAME = Contract.OBJECT_MASK.name, LABEL = Contract.OBJECT_MASK.label }

local POLYGON_WHAT = "Mask/Polygon"

function ObjectMask.corners(frame, box)
    local right, bottom = box.x + box.width, box.y + box.height
    local corners = {}
    for index, corner in ipairs({ { box.x, box.y }, { right, box.y }, { box.x, bottom }, { right, bottom } }) do
        local x, y = frame.toStored(corner[1], corner[2])
        corners[index] = { X = x, Y = y }
    end
    return corners
end

function ObjectMask.component(corners, operation)
    local component = MaskTypes.selection(Contract.OBJECT_MASK, operation)
    component.Gesture = {
        MaskTypes.encode({ What = POLYGON_WHAT, MaskActive = true, Points = corners }, MaskTypes.ADD),
    }
    return component
end

function ObjectMask.isObject(component)
    return component.What == AIMaskData.KIND
        and component.MaskSubType == Contract.OBJECT_MASK.stored.MaskSubType
        and component.MaskSubCategoryID == nil
        and type(component.Gesture) == "table"
        and #component.Gesture > 0
end

return ObjectMask
