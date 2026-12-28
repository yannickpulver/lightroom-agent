local PluginLoader = require "PluginLoader"
local AIMaskData = PluginLoader.load "masks/AIMaskData"
local Contract = PluginLoader.load "Contract"
local MaskFields = PluginLoader.load "masks/MaskFields"

local MaskRefinement = {}

local STORED_FORMAT = "%." .. Contract.STORED_MASK_DECIMAL_PLACES .. "f"
local REPORTED_FORMAT = "%.2f"

local function rescaled(value, from, to, exponent)
    local size = to * (math.min(math.abs(value), from) / from) ^ exponent
    return value < 0 and -size or size
end

local function storedOf(slider, value)
    if value == 0 then return nil end
    return tonumber(
        string.format(STORED_FORMAT, rescaled(value, slider.maximum, slider.stored_maximum, slider.exponent))
    )
end

local function valueOf(slider, stored)
    if stored == nil or stored == 0 then return 0 end
    if type(stored) ~= "number" or stored ~= stored then return nil end
    if stored < 0 and slider.minimum == 0 then return nil end
    return tonumber(
        string.format(REPORTED_FORMAT, rescaled(stored, slider.stored_maximum, slider.maximum, 1 / slider.exponent))
    )
end

function MaskRefinement.supports(component) return component.What == AIMaskData.KIND end

function MaskRefinement.report(context, tool, component)
    for _, slider in ipairs(Contract.MASK_REFINEMENT) do
        tool[slider.name] = MaskFields.toolValue(context, tool, slider.name, valueOf(slider, component[slider.stored]))
    end
end

function MaskRefinement.differing(component, requested)
    local names = {}
    for _, slider in ipairs(Contract.MASK_REFINEMENT) do
        local value = requested[slider.name]
        if value ~= nil and valueOf(slider, component[slider.stored]) ~= value then names[#names + 1] = slider.name end
    end
    return names
end

function MaskRefinement.store(component, requested)
    for _, slider in ipairs(Contract.MASK_REFINEMENT) do
        local value = requested[slider.name]
        if value ~= nil then component[slider.stored] = storedOf(slider, value) end
    end
end

return MaskRefinement
