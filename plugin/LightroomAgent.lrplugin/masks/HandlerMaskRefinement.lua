local LrApplication = import "LrApplication"

local PluginLoader = require "PluginLoader"
local CatalogWrite = PluginLoader.load "catalog/CatalogWrite"
local GuardedMaskWrite = PluginLoader.load "masks/GuardedMaskWrite"
local Log = PluginLoader.load "shared/Log"
local MaskAddressing = PluginLoader.load "masks/MaskAddressing"
local MaskRefinement = PluginLoader.load "masks/MaskRefinement"
local PhotoLookup = PluginLoader.load "catalog/PhotoLookup"
local PhotoRecord = PluginLoader.load "catalog/PhotoRecord"
local Reply = PluginLoader.load "shared/Reply"

local MaskRefinementHandler = {}

local function requireRefinable(component, toolId)
    if MaskRefinement.supports(component) then return end
    Reply.refuse(
        string.format(
            "Tool %s is a %s mask; Lightroom has these sliders only on AI selections",
            toolId,
            tostring(component.What)
        )
    )
end

function MaskRefinementHandler.refineMask(args, context)
    local catalog = LrApplication.activeCatalog()
    local photo = PhotoLookup.requireOne(catalog, args.photo_ids[1])
    local photoId = PhotoRecord.idOf(photo)
    local written = GuardedMaskWrite.apply(context, catalog, photo, {
        description = "Refine mask",
        build = function(entries)
            local _, _, component = MaskAddressing.tool(photo, entries, args.tool_id)
            requireRefinable(component, args.tool_id)
            if #MaskRefinement.differing(component, args) == 0 then return CatalogWrite.NOTHING end
            MaskRefinement.store(component, args)
            return entries
        end,
        readBackProblem = function(actual)
            local _, _, component = MaskAddressing.tool(photo, actual, args.tool_id)
            local differing = MaskRefinement.differing(component, args)
            if #differing > 0 then return "Lightroom stored another value for " .. table.concat(differing, " and ") end
        end,
    })
    local entryIndex, _, component = MaskAddressing.tool(photo, written.entries, args.tool_id)
    local result = {
        photo_id = photoId,
        mask_id = tostring(written.entries[entryIndex].CorrectionID),
        tool_id = tostring(component.MaskID),
    }
    MaskRefinement.report(context, result, component)
    Log.info(string.format("Refined tool %s in mask %s on photo %s", result.tool_id, result.mask_id, photoId))
    return result
end

return MaskRefinementHandler
