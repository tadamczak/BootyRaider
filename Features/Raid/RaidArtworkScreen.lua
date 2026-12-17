local Raider = BootyRaider
local UI = Raider.UI.ComponentsAPI
local Artwork = {}
Raider.Artwork = Artwork

local textures = "Interface\\AddOns\\BootyRaider\\Textures\\"
local libraryTextures = "Interface\\AddOns\\BootyLib\\Textures\\"
local graphite = libraryTextures .. "GraphiteBackground.tga"
local rough = UI.ClassicAsset("Surfaces\\header.tga")
local black = {color = {0, 0, 0, 1}, fade = false}
local main = {
    default = {path = graphite, aspect = 768 / 504, uvLeft = 64 / 1024, uvRight = 832 / 1024, uvBottom = 504 / 512, cover = true, fade = "graphite"},
    battlefield = {path = libraryTextures .. "RaidContentBackground.tga", aspect = (16 / 9) / 0.92, uvBottom = 0.92, tint = 0.32, cover = true, fade = "battlefield"},
    ragnaros = {path = textures .. "RaidBackground\\Ragnaros.tga", aspect = 1024 / 410, uvBottom = 410 / 512, cover = true, fade = true},
    suiteHeader = {path = libraryTextures .. "DarkRoughBackground.tga", aspect = 16 / 9,
        uvRight = 896 / 1024, uvBottom = 504 / 512, cover = true, fade = "graphite"},
    black = black,
}
local header = {
    default = {path = graphite, aspect = 16 / 9, uvRight = 896 / 1024, uvBottom = 504 / 512, cover = true, fade = true},
    battlefieldSky = {path = textures .. "RaidHeaderBattlefield.tga", aspect = 8, cover = true, fade = true},
    reliefSky = {path = textures .. "RaidHeaderRelief.tga", aspect = 8, cover = true, fade = true},
    black = black,
    suiteHeader = {path = rough, fade = true},
}
for _, choice in ipairs(Raider.RaidBackgrounds.Choices) do
    local key = choice.value
    if not main[key] then
        local filename = string.upper(string.sub(key, 1, 1)) .. string.sub(key, 2)
        main[key] = {path = textures .. "RaidBackground\\" .. filename .. ".tga", aspect = 16 / 9,
            uvRight = 896 / 1024, uvBottom = 504 / 512, cover = true, fade = true}
    end
end

function Artwork.Main(value)
    return main[Raider.RaidBackgrounds.Resolve(value).value]
end

function Artwork.Header(value)
    return header[Raider.RaidHeaderBackgrounds.Resolve(value).value]
end

local function ResolveBody()
    return Artwork.Main(Raider.Database.GetSetting("raidWindowBackground"))
end

local function ResolveHeader()
    return Artwork.Header(Raider.Database.GetSetting("raidWindowHeaderBackground"))
end

function Artwork.Settings()
    return ResolveHeader(), ResolveBody()
end

local windows = {}
function Artwork.AttachWindow(frame, headerBottom, bodyTop, skinnedPanel)
    if not UI.CreateBoundArtwork then return end
    local existing = windows[frame]
    if existing then
        if bodyTop and existing.top ~= bodyTop then
            existing.body:ClearAllPoints()
            existing.body:SetPoint("TOPLEFT", frame, "TOPLEFT", existing.inset, -bodyTop)
            existing.body:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -existing.inset, existing.inset)
            existing.top = bodyTop
        end
        return existing.refresh
    end
    local divider = frame.projectDivider
    -- Classic panels can allocate their opaque fill when the skin is switched.
    -- Keep artwork above that fill and inside the skin's six-unit border.
    local inset = skinnedPanel and 6 or 4
    local layer = skinnedPanel and "BORDER" or nil
    local title = UI.CreateContainer(nil, frame)
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -inset)
    if divider then
        title:SetPoint("BOTTOMRIGHT", divider, "TOPRIGHT", 0, 0)
    else
        title:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -inset, -(headerBottom or 28))
    end
    local body = UI.CreateContainer(nil, frame)
    if bodyTop then
        body:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -bodyTop)
    elseif divider then
        body:SetPoint("TOPLEFT", divider, "BOTTOMLEFT", 0, 0)
    else
        body:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -(headerBottom or 28))
    end
    body:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset, inset)
    local setTitle = UI.CreateBoundArtwork(frame, title, true, ResolveHeader, layer)
    local setBody = UI.CreateBoundArtwork(frame, body, false, ResolveBody, layer)
    local headerOnly = false
    local function Refresh()
        local collapsed = divider and not divider:IsShown() or false
        if collapsed ~= headerOnly then
            headerOnly = collapsed
            title:ClearAllPoints()
            title:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -inset)
            if collapsed then title:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset, inset)
            else title:SetPoint("BOTTOMRIGHT", divider, "TOPRIGHT", 0, 0) end
        end
        setTitle(ResolveHeader())
        if collapsed then setBody(nil) else setBody(ResolveBody()) end
    end
    windows[frame] = {refresh = Refresh, body = body, top = bodyTop, inset = inset}
    if frame:IsVisible() then Refresh() end
    return Refresh
end

function Artwork.RefreshWindows()
    for frame, entry in pairs(windows) do
        if frame:IsVisible() then entry.refresh() end
    end
end
