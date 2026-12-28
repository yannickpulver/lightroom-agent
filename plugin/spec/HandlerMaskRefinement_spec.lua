local helper = require "spec_helper"
local JSON = require "shared/JSON"
local Store = require "fake_mask_store"

local correction = Store.correction

local function subject(overrides)
    local component = {
        What = "Mask/Image",
        MaskActive = true,
        MaskInverted = false,
        MaskBlendMode = 0,
        MaskValue = 1,
        MaskName = "Subject",
        MaskID = "C1T1",
        MaskSyncID = "SC1T1",
        MaskSubType = 1,
        MaskDigest = "D1",
    }
    for key, value in pairs(overrides or {}) do
        component[key] = value
    end
    return component
end

local function setup(overrides, opts)
    opts = opts or {}
    opts.photos = {
        {
            id = "1",
            transformWrite = opts.transform,
            entries = {
                correction("Subject", {
                    subject(overrides),
                    Store.linearComponent({ MaskID = "C1T2" }),
                    Store.radialComponent({ MaskID = "C1T3" }),
                    Store.brushComponent({ MaskID = "C1T4" }),
                }, { CorrectionID = "C1" }),
                correction("Sky", { subject({ MaskID = "C2T1", MaskSubType = 2 }) }, { CorrectionID = "C2" }),
            },
        },
    }
    return Store.guardedHandler("masks/HandlerMaskRefinement", { "masks/MaskRefinement" }, opts)
end

local function request(values)
    local args = { photo_ids = { "1" }, tool_id = "C1T1" }
    for key, value in pairs(values) do
        args[key] = value
    end
    return args
end

describe("HandlerMaskRefinement.refineMask", function()
    for _, case in ipairs({
        { "feather", 1, "Feather", 0.000158 },
        { "feather", 20, "Feather", 0.210122 },
        { "feather", 50, "Feather", 1.894646 },
        { "feather", 100, "Feather", 10 },
        { "edge", -50, "EdgeShift", -5 },
        { "edge", -20, "EdgeShift", -2 },
        { "edge", 1, "EdgeShift", 0.1 },
        { "edge", 50, "EdgeShift", 5 },
    }) do
        local field, value, key, stored = case[1], case[2], case[3], case[4]
        it(string.format("stores %s %d as Lightroom's own slider does", field, value), function()
            local Handler, stores = setup()

            local result = Handler.refineMask(request({ [field] = value }))

            assert.are.equal(stored, stores["1"].entries[1].CorrectionMasks[1][key])
            assert.are.equal(value, result[field])
            assert.are.equal(1, #stores["1"].writes)
        end)
    end

    it("changes only the given slider and leaves every other field and mask", function()
        local Handler, stores = setup({ Feather = 0.210122, EdgeShift = 3 })
        local expected = Store.clone(stores["1"].entries)
        expected[1].CorrectionMasks[1].EdgeShift = -1

        local result = Handler.refineMask(request({ edge = -10 }))

        assert.are.same(expected, stores["1"].entries)
        assert.are.same({ photo_id = "1", mask_id = "C1", tool_id = "C1T1", feather = 20, edge = -10 }, result)
    end)

    it("clears a slider at 0 as Lightroom does", function()
        local Handler, stores = setup({ Feather = 1, EdgeShift = 3 })

        local result = Handler.refineMask(request({ feather = 0, edge = 0 }))

        local component = stores["1"].entries[1].CorrectionMasks[1]
        assert.is_nil(component.Feather)
        assert.is_nil(component.EdgeShift)
        assert.are.equal(0, result.feather)
        assert.are.equal(0, result.edge)
    end)

    it("writes nothing when the sliders already hold the values", function()
        local Handler, stores = setup({ Feather = 0.210122 })

        local result = Handler.refineMask(request({ feather = 20, edge = 0 }))

        assert.are.equal(0, #stores["1"].writes)
        assert.are.equal(20, result.feather)
        assert.are.equal(0, result.edge)
    end)

    it("refuses on an uncertified Lightroom, leaving the photo alone", function()
        local Handler, stores = setup(nil, { maskWrites = { refuse = "Mask geometry writes are not certified." } })

        local refusal = helper.failedOf(function() Handler.refineMask(request({ feather = 20 })) end)

        assert.matches("not certified", refusal, 1, true)
        assert.are.equal(0, #stores["1"].writes)
    end)

    it("replaces a stored value it cannot read", function()
        local Handler, stores = setup({ Feather = "wide" })

        local result = Handler.refineMask(request({ feather = 20 }))

        assert.are.equal(0.210122, stores["1"].entries[1].CorrectionMasks[1].Feather)
        assert.are.equal(20, result.feather)
        assert.is_nil(result.unreadable)
    end)

    it("names the slider it was not asked about when its stored value is unreadable", function()
        local Handler = setup({ Feather = "wide" })
        local context = helper.requestContext()

        local result = Handler.refineMask(request({ edge = 5 }), context)

        assert.are.equal(JSON.null, result.feather)
        assert.are.same({ "feather" }, result.unreadable)
        assert.matches("Tool C1T1 has unreadable stored values for feather", context.warnings[1], 1, true)
    end)

    for tool, kind in pairs({ C1T2 = "Mask/Gradient", C1T3 = "Mask/CircularGradient", C1T4 = "Mask/Aggregate" }) do
        it("refuses a " .. kind .. " before writing", function()
            local Handler, stores = setup()

            local refusal = helper.failedOf(function() Handler.refineMask(request({ tool_id = tool, feather = 5 })) end)

            assert.are.equal(
                "Tool " .. tool .. " is a " .. kind .. " mask; Lightroom has these sliders only on AI selections",
                refusal
            )
            assert.are.equal(0, #stores["1"].writes)
        end)
    end

    for name, change in pairs({
        ["a value Lightroom changed"] = {
            values = { feather = 20 },
            transform = function(component) component.Feather = 3 end,
        },
        ["a value Lightroom dropped"] = {
            values = { edge = 20 },
            transform = function(component) component.EdgeShift = nil end,
        },
        ["a slider that did not clear"] = {
            values = { feather = 0 },
            transform = function(component) component.Feather = 1 end,
        },
    }) do
        it("puts the masks back after " .. name, function()
            local Handler, stores = setup({ Feather = 1 }, {
                transform = function(written, number)
                    if number == 1 then change.transform(written[1].CorrectionMasks[1]) end
                    return written
                end,
            })
            local before = Store.clone(stores["1"].entries)

            local refusal = helper.failedOf(function() Handler.refineMask(request(change.values)) end)

            assert.matches("previous masks were restored", refusal, 1, true)
            assert.are.same(before, stores["1"].entries)
        end)
    end
end)
