local LrApplication = import "LrApplication"

local PluginLoader = require "PluginLoader"
local AIMaskCompute = PluginLoader.load "masks/AIMaskCompute"
local AiSelection = PluginLoader.load "masks/AiSelection"
local HandlerAiMasks = PluginLoader.load "masks/HandlerAiMasks"
local Log = PluginLoader.load "shared/Log"
local MaskAddressing = PluginLoader.load "masks/MaskAddressing"
local MaskTypes = PluginLoader.load "masks/MaskTypes"
local MaskValues = PluginLoader.load "masks/MaskValues"
local PhotoLookup = PluginLoader.load "catalog/PhotoLookup"
local PhotoRecord = PluginLoader.load "catalog/PhotoRecord"

local MaskCreateHandler = {}

function MaskCreateHandler.createAIMask(context, catalog, photo, args)
    local values = args.adjustments or {}
    local selection = AiSelection.of(context, catalog, photo, args)
    local own = AIMaskCompute.run(context, catalog, photo, {
        description = "Add " .. selection.label .. " Mask",
        subject = selection.maskNoun,
        expected = 1,
        build = function(entries)
            entries[#entries + 1] = MaskAddressing.newMask(selection.label, selection.component(MaskTypes.ADD), values)
            return entries
        end,
    }).own[1]
    return {
        mask_id = tostring(own.CorrectionID),
        adjustments = next(values) and MaskValues.adjustmentsOf(own, values) or nil,
    }
end

function MaskCreateHandler.createMask(args, context)
    if args.type == "people" or args.type == "landscape" then return HandlerAiMasks.createMask(args, context) end
    local catalog = LrApplication.activeCatalog()
    local photo = PhotoLookup.requireOne(catalog, args.photo_ids[1])
    local photoId = PhotoRecord.idOf(photo)

    local created = MaskCreateHandler.createAIMask(context, catalog, photo, args)
    Log.info(string.format("Created %s mask %s on photo %s", args.type, created.mask_id, photoId))

    return { photo_id = photoId, type = args.type, mask_id = created.mask_id, adjustments = created.adjustments }
end

return MaskCreateHandler
