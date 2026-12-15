-- Draws Forever's atlases in Retail. Retail's atlas table lacks them (or has older art under the same name, e.g.
-- gamepad-actionbar-bg is a D-pad cross in Retail), so every atlas Forever's controller UI names is drawn from the
-- Forever file shipped in Art/ with Forever's own coordinates (AtlasData.lua). Same result as Texture:SetAtlas in
-- Forever: file, texture coordinates, tiling and, with useAtlasSize, the atlas size.
local _, NS = ...
local ATLAS = NS.ATLAS
local PATH = "Interface\\AddOns\\VeritasUI_Gamepad\\Art\\"

function NS.SetAtlas(tex, name, useAtlasSize, filterMode)
    local a = name and ATLAS[name]
    if not a then
        return tex:SetAtlas(name, useAtlasSize, filterMode)
    end
    tex:SetTexture(PATH .. a[1], a[8] and "REPEAT" or nil, a[9] and "REPEAT" or nil, filterMode)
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
        button["Set" .. state .. "Texture"](button, PATH .. a[1])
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
