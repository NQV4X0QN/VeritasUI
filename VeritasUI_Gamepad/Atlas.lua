-- Draws Forever's atlases in Retail. Retail's atlas table lacks them (or has older art under the same name, e.g.
-- gamepad-actionbar-bg is a D-pad cross in Retail), so every atlas Forever's controller UI names is drawn from the
-- Forever file shipped in Art/ with Forever's own coordinates (AtlasData.lua). Same result as Texture:SetAtlas in
-- Forever: file, texture coordinates, tiling and, with useAtlasSize, the atlas size.
local _, NS = ...
local ATLAS = NS.ATLAS
local PATH = "Interface\\AddOns\\VeritasUI_Gamepad\\Art\\"
-- AtlasData names files by FileDataID (a number, shipped as Art/<id>); a file named with its full path (art shared
-- from VeritasUI_Lib's Media) is used as it is.
local function File(f)
    if type(f) == "string" and f:find("^Interface\\") then return f end
    return PATH .. f
end

-- Retail atlases still drawn in Forever's brown (owner decision 2026-12-15: Retail's grey metal; owner 2026-12-17:
-- the footer looked Forever-tinted). Retail ships the footer art under the same names and file as Forever (atlas
-- 3022, file 6227249), so Prompts.lua draws it with Retail's own SetAtlas to keep the nine-slice margins -- and with
-- it Forever's warm border: gamepad-footer-slot-frameneutral averages (52, 49, 43) in Retail's file, (52, 49, 47)
-- after scripts/retail_tint_blp.py (measured 2026-12-17; the slot background and the enabled / focused borders
-- match within 1). Its pixels are all low-saturation brown (3 of 310 above 0.4), which that script maps to grey of
-- the same luminance times Retail's metal (97, 95, 92); desaturating and multiplying by that tint scaled to 1 does
-- the same on the GPU (about 2.5 % darker: a vertex colour cannot exceed 1).
local RETAIL_TINT = { ["gamepad-footer-slot-frameneutral"] = true }
local TINT_R, TINT_G, TINT_B = 1, 95 / 97, 92 / 97

local function Tint(tex, name)
    if RETAIL_TINT[name] then
        tex:SetDesaturation(1)
        tex:SetVertexColor(TINT_R, TINT_G, TINT_B)
        tex.vuiTinted = true
    elseif tex.vuiTinted then
        tex:SetDesaturation(0)
        tex:SetVertexColor(1, 1, 1)
        tex.vuiTinted = nil
    end
end

function NS.SetAtlas(tex, name, useAtlasSize, filterMode)
    local a = name and ATLAS[name]
    if not a then
        Tint(tex, name)
        return tex:SetAtlas(name, useAtlasSize, filterMode)
    end
    Tint(tex, name)
    tex:SetTexture(File(a[1]), a[8] and "REPEAT" or nil, a[9] and "REPEAT" or nil, filterMode)
    tex:SetTexCoord(a[4], a[5], a[6], a[7])
    if useAtlasSize then tex:SetSize(a[2], a[3]) end
    tex.vuiAtlas = name
    return true
end

function NS.GetAtlas(tex)
    return tex.vuiAtlas or tex:GetAtlas()
end

-- Button state textures (method = "SetNormalAtlas", "SetCheckedTexture", ...). A Forever atlas goes on the button's
-- own state texture (created by the button's Set<State>Texture if it has none); anything else (a Retail atlas, a
-- file path, nil) goes to the button's own method unchanged.
function NS.SetButtonAtlas(button, method, name, ...)
    local a = type(name) == "string" and ATLAS[name]
    if not a then
        return button[method](button, name, ...)
    end
    local state = method:match("^Set(%a-)Atlas$") or method:match("^Set(%a-)Texture$")
    local tex = button["Get" .. state .. "Texture"](button)
    if not tex then
        button["Set" .. state .. "Texture"](button, File(a[1]))
        tex = button["Get" .. state .. "Texture"](button)
    end
    return NS.SetAtlas(tex, name)
end

function NS.GetAtlasInfo(name)
    local a = ATLAS[name]
    if not a then return C_Texture.GetAtlasInfo(name) end
    return { file = a[1], width = a[2], height = a[3], leftTexCoord = a[4], rightTexCoord = a[5],
        topTexCoord = a[6], bottomTexCoord = a[7], tilesHorizontally = a[8], tilesVertically = a[9] }
end
