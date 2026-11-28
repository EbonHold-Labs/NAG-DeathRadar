--- NAG Death Radar: the radar. A round frame with the player at the centre, `yards` yards to the rim, THE FACING
--- UP: the picture turns with the character and the arrow never does (with no facing to read it is north up).
--- The data cells around the player are drawn as they are: rectangles in the intensity colours (light blue,
--- yellow, red), side by side at their true spots, turned with the facing and cut by the radar's circle, a
--- miniature of the world map's grid. They come from the file's finest grid (`fine` when it has the map); where
--- more than MAX_BLIPS could fall inside the rim (a small map, a long range), 2 x 2 cells fold into one, keeping
--- the hottest, until they fit. The cell under the player and the hot cells always read the finest grid.
--- The nearest HOT cell (q / 100 at or above the `hot` setting) has a marker at its spot, held at the rim when it
--- lies past it, and its distance under the radar. While the player stands in a hot cell the rim turns red
--- (setting rimTint, on by default; no glow and no sound, relay 3459 Q1).
---
--- WHERE THINGS ARE. Everything is measured on the map the player stands on: the player's and the cells' map
--- fractions, turned into yards by the map's size in yards, which is read through C_Map.GetWorldPosFromMapPos at
--- the map's corners (C_Map.GetMapWorldSize where those give nothing). UnitPosition is never read, so two yard
--- sources are never mixed. Every client read is guarded with pcall and issecretvalue; a read that is not plain
--- shows "no position here" and draws nothing; that and "no data for this map" dim the radar to 30 %.
---
--- PAINT AND TURN. A paint every 0.1 s (where the player is, which cells are near); between two paints the
--- facing is followed every frame and only the pieces that moved are touched (SetPoint on a change only). The
--- OnUpdate runs only while the radar is shown and there is data: with no data the centre says "no data yet"
--- and nothing ticks.
---
--- MOUSE. The radar takes the mouse only while Alt is held, so clicks on the world under it are never
--- swallowed: Alt + left-drag moves it (unless locked or docked), Alt + right-click opens its menu (the settings
--- panel where the client has no MenuUtil) and Alt + hover shows the data line (both out of combat).
---
--- THE LOOK (owner, 2026-10-29: "the simplest one, no ornaments around the ring ... look like the totem radar by
--- default"): NAG's totem radar's, a thin black rim inside a 44 px circle over a 30 % black field, at 0.85 scale.
--- The ornament rings and grids stay as opt-in art.
--- DOCKED (setting `dock`, the menu, /ndr minimap, /ndr unify): "minimap" sits on the minimap's centre at its size,
--- half see-through, no arrow, north up unless the player's minimap rotates (as the totem radar's minimap mode);
--- "totem" sits on NAG's totem radar frame at its size and leaves the ring to it (own rim, field and arrow hidden),
--- so the two read as one ring, on one scale: the totem radar's yards to the rim (40), not the death radar's own.
--- While the totem radar is missing or hidden a "totem" radar is drawn free, as usual.
---
--- The geometry and the drawing helpers (ToPlane, ToScreen, circleMask, maskWith, placeAt, the build, the
--- drag and the OnUpdate) are copied from NAG's Shaman totem radar (NAG/camelot/etn1.lua), and the position and
--- facing reads from NAG's totem reach (NAG/camelot/mnc3.lua mapRead, facingRead), same organisation, same
--- licence. The ring and grid art (Media/frame1, 2, 8, 10 and radarGrids1, 2) are Fonsas's own, from
--- FonsasDeathRadar, free to use (relay 3457); a plain ring and field drawn under them stay if the art does
--- not load or is switched off. His frame7 is left out: a red ring would read as the hot tint.
---
--- License: CC BY-NC 4.0 (https://creativecommons.org/licenses/by-nc/4.0/legalcode)
--- Authors: @Rakizi, @Fonsas

local _, ns = ...

local type, pairs, ipairs, pcall, floor, ceil, sqrt = type, pairs, ipairs, pcall, math.floor, math.ceil, math.sqrt
local min, max = math.min, math.max

local R = {}
table.insert(ns.modules, R)
ns.Radar = R

local RADIUS = 44         -- pixels from the centre to the rim (the field): the totem radar's
local BORDER = 3          -- the plain rim, pixels, just inside the field's edge (the totem radar's)
local POINTER = 12        -- the nearest-hot marker, pixels
local ARROW_SIZE = 14
local MAX_BLIPS = 200     -- cells drawn at most: the grid is coarsened until the rim holds no more; the hottest are kept
local TICK = 0.1          -- seconds between two paints
local MEDIA = "Interface\\AddOns\\NAGDeathRadar\\Media\\"
local CIRCLE_MASK = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local DISC = CIRCLE_MASK  -- a white disc on transparent: tinted, the nearest-hot marker
local ARROW = "Interface\\Minimap\\MinimapArrow"
-- Fonsas's rings (Media/frameN.png, 250 x 250), each as a share of the width. `hole`: the widest radius of the
-- hole (alpha > 128, 72 rays out of the centre), so no gap shows between the field and the ring. `outer`: the
-- furthest corner of any opaque pixel from the centre (125, 125), every pixel read, so the frame holds it all.
local RINGS = {
    [1] = { file = "frame1.png", hole = 0.314, outer = 0.509 },  -- dark iron, dragons (hole 78.5 px, edge 127.35)
    [2] = { file = "frame2.png", hole = 0.342, outer = 0.457 },  -- plain silver (85.5, 114.28)
    [8] = { file = "frame8.png", hole = 0.284, outer = 0.490 },  -- spiked dark (71, 122.43)
    [10] = { file = "frame10.png", hole = 0.354, outer = 0.495 }, -- cyan tech (88.5, 123.82)
}
-- The hot ring (Media/HotRing.tga, ours, tools/make_hotring.py): a white band from HOT_INNER to HOT_OUTER of its
-- width from the centre, tinted red and laid OVER the ring art while the player stands in a hot cell, so the
-- cue is the same plain red whatever the art's colours (a tint of the art itself turns cyan or iron dark, not
-- red). With the art: its inner edge on the art's hole. Without: its outer edge on the plain rim's.
local HOT_RING = "HotRing.tga"
local HOT_INNER, HOT_OUTER = 0.425, 0.5
local HOT_COLOR = { 1, 0.1, 0.1, 0.9 }
-- The grids (Media/radarGridsN.png, 250 x 250): both discs measure the same, radius 98.5 to 102 px.
local GRIDS = { [1] = "radarGrids1.png", [2] = "radarGrids2.png" } -- green, blue
local GRID_DISC = 0.40    -- the disc's radius as a share of the width (100 of 250 px)
local DIM = 0.3           -- the radar's alpha with no position or no data for the map
local FIELD_ALPHA = 0.3   -- the black inside the rim (the totem radar's)
local MINIMAP_ALPHA = 0.5 -- the whole radar on the minimap (the totem radar's)
local RIM_COLOR, RIM_HOT = { 0, 0, 0, 1 }, { 0.9, 0.1, 0.1, 1 }
local NO_POSITION = "no position here"

R.RADIUS, R.BORDER, R.POINTER, R.MAX_BLIPS, R.TICK, R.DIM = RADIUS, BORDER, POINTER, MAX_BLIPS, TICK, DIM
R.LIMIT = RADIUS - POINTER / 2 -- the rim clamp: the marker's whole circle stays inside the field

local isSecret = ns.IsSecret

-- ============================ docking ============================

--- NAG's totem radar frame and module while the frame is shown (NAG's AceAddon module CamelotTotemRadar), or nil.
local function totemFrame()
    local nag = _G.NAG
    if type(nag) ~= "table" or type(nag.GetModule) ~= "function" then return nil end
    local ok, m = pcall(nag.GetModule, nag, "CamelotTotemRadar", true)
    local f = ok and type(m) == "table" and m.frame
    if type(f) ~= "table" then return nil end
    local okS, shown = pcall(f.IsShown, f)
    if okS and shown == true then return f, m end
end
R.TotemFrame = totemFrame

local function minimapTurns()
    local ok, v = pcall(_G.GetCVar, "rotateMinimap")
    return ok and not isSecret(v) and (v == "1" or v == 1)
end

--- What the radar sits on for the settings: the target frame (or nil: free), whether that is the minimap (itself or
--- the totem radar on it), the scale that fits the radar's field to the target's width, and the yards to the rim:
--- unified, the totem radar's (owner, 2026-10-29: one scale in one ring; its module's YARDS, else 40), else nil.
local TOTEM_YARDS = 40
local FREE_STRATA = "MEDIUM" -- a UIParent child's own
local function dockOn(s)
    local target, onMinimap, yards
    local M = _G.Minimap
    local okM, mShown = false, false
    if s.dock == "minimap" and type(M) == "table" then okM, mShown = pcall(M.IsShown, M) end
    if okM and mShown == true then -- a hidden minimap, like a hidden totem radar: drawn free
        target, onMinimap = M, true
    elseif s.dock == "totem" then
        local f, m = totemFrame()
        if f then
            target = f
            local ok, v = pcall(m.OnMinimap, m)
            onMinimap = ok and v == true
            local y = m.YARDS
            yards = type(y) == "number" and not isSecret(y) and y > 0 and y or TOTEM_YARDS
        end
    end
    if not target then return nil end
    local scale = 1
    local okW, width = pcall(target.GetWidth, target)
    local okM, tScale = pcall(target.GetEffectiveScale, target)
    local okU, uiScale = pcall(UIParent.GetEffectiveScale, UIParent)
    if okW and okM and okU and type(width) == "number" and type(tScale) == "number" and type(uiScale) == "number"
        and width > 0 and uiScale > 0 then
        scale = width * tScale / (RADIUS * 2 * uiScale)
    end
    return target, onMinimap, scale, yards
end
R.DockOn = dockOn

-- ============================ the picture's maths (etn1) ============================

--- Screen offsets from the centre for a spot dx yards north and dy yards west of the player, for a player facing
--- `facing` (radians from north, turning left; nil = north), at `scale` pixels per yard. THE FACING IS UP: a spot
--- ahead is above the centre, one to the left is left of it. The TRUE spot, however far.
function R.ToPlane(dx, dy, facing, scale)
    local c, s = math.cos(facing or 0), math.sin(facing or 0)
    local ahead, left = dx * c + dy * s, dy * c - dx * s
    return -left * scale, ahead * scale
end

--- The same spot held inside the rim: a spot past it keeps its direction at the border.
function R.ToScreen(dx, dy, facing, scale, limit)
    local x, y = R.ToPlane(dx, dy, facing, scale)
    limit = limit or R.LIMIT
    local r = sqrt(x * x + y * y)
    if r > limit then x, y = x * limit / r, y * limit / r end
    return x, y
end

--- Yards north and west from the player (map fractions px, py) to the middle of 0-based cell (ix, iy) on a map
--- W x H yards. Map fractions grow east (x) and south (y).
function R.CellVector(px, py, ix, iy, W, H, grid)
    return (py - ns.CellCentre(iy, grid)) * H, (px - ns.CellCentre(ix, grid)) * W
end

-- A cell's corners in SetVertexOffset's order (1 upper left, 2 lower left, 3 upper right, 4 lower right), as
-- signs of (screen x, screen y) on a north-up picture.
local CORNERS = { { -1, 1 }, { -1, -1 }, { 1, 1 }, { 1, -1 } }

--- The four SetVertexOffset offsets (pixels, y up, in CORNERS' order) that turn a cell drawn cellW x cellH yards
--- (east-west x north-south) at `scale` pixels per yard to the picture for facing `f`: each corner goes where
--- R.ToPlane puts it, so the cell turns with the spots.
function R.Corners(cellW, cellH, f, scale)
    local out = {}
    for k, c in ipairs(CORNERS) do
        local x, y = R.ToPlane(c[2] * cellH / 2, -c[1] * cellW / 2, f, scale)
        out[k] = { x - c[1] * cellW * scale / 2, y - c[2] * cellH * scale / 2 }
    end
    return out
end

--- The cells per side the picture draws for a map W x H yards whose finest grid has `grid` cells per side, at
--- `yards` to the rim: the finest whole divisor of `grid` (each drawn cell folds whole source cells) at which no
--- more than 90 % of `cap` cells could lie within the rim plus half a cell's diagonal. Counted by area, every cell
--- full, so the choice holds as the player walks; the 10 % covers the few cells a lattice adds over the area.
function R.DrawGrid(grid, W, H, yards, cap)
    for n = grid, 2, -1 do
        if grid % n == 0 then
            local cw, ch = W / n, H / n
            local reach = yards + sqrt(cw * cw + ch * ch) / 2
            if min(n * n, math.pi * reach * reach / (cw * ch)) <= 0.9 * cap then return n end
        end
    end
    return 1
end

--- The hot cells of a map's grid: every cell at or above the threshold (q / 100), as { ix, iy } pairs.
function R.HotCells(md, hot)
    local list = {}
    for ix, col in pairs(md) do
        for iy, q in pairs(col) do
            if q / 100 >= hot then list[#list + 1] = { ix, iy } end
        end
    end
    return list
end

--- The nearest hot cell: its distance in yards and its vector (yards north, yards west), or nil.
function R.NearestHot(list, px, py, W, H, grid)
    local best, bx, by
    for i = 1, #list do
        local dx, dy = R.CellVector(px, py, list[i][1], list[i][2], W, H, grid)
        local d = dx * dx + dy * dy
        if not best or d < best then best, bx, by = d, dx, dy end
    end
    if best then return sqrt(best), bx, by end
end

-- ============================ client reads (mnc3, adapted) ============================

--- The player's map and map position: its state, and when plain the uiMapID and the fractions x, y.
local function mapRead()
    local M = _G.C_Map
    if type(M) ~= "table" or type(M.GetBestMapForUnit) ~= "function" or type(M.GetPlayerMapPosition) ~= "function" then
        return "n/a"
    end
    local ok, mapID = pcall(M.GetBestMapForUnit, "player")
    if not ok then return "error" end
    if isSecret(mapID) then return "hidden" end
    if type(mapID) ~= "number" then return "nil" end
    local okPos, pos = pcall(M.GetPlayerMapPosition, mapID, "player")
    if not okPos then return "error" end
    if isSecret(pos) then return "hidden" end
    if pos == nil then return "nil" end
    local okXY, x, y = pcall(function() return pos:GetXY() end)
    if not okXY then return "error" end
    if isSecret(x) or isSecret(y) then return "hidden" end
    if type(x) ~= "number" or type(y) ~= "number" then return "nil" end
    return "plain", mapID, x, y
end
R.MapRead = mapRead

--- GetPlayerFacing: its state, and when plain the radians (from north, turning left).
local function facingRead()
    local f = _G.GetPlayerFacing
    if type(f) ~= "function" then return "n/a" end
    local ok, v = pcall(f)
    if not ok then return "error" end
    if isSecret(v) then return "hidden" end
    if type(v) ~= "number" then return "nil" end
    return "plain", v
end
R.FacingRead = facingRead

--- One world position (x north, y west, yards) of a map fraction, or nil.
local function worldAt(M, map, fx, fy)
    local okV, v = pcall(_G.CreateVector2D, fx, fy)
    if not okV or v == nil then return nil end
    local ok, continent, world = pcall(M.GetWorldPosFromMapPos, map, v)
    if not ok or isSecret(continent) or isSecret(world) or world == nil then return nil end
    local okXY, x, y = pcall(function() return world:GetXY() end)
    if not okXY or isSecret(x) or isSecret(y) or type(x) ~= "number" or type(y) ~= "number" then return nil end
    return x, y
end

--- A map's size in yards (W east-west, H north-south), or nil. From the world positions of its north-west and
--- south-east corners (world X points north, world Y points west); C_Map.GetMapWorldSize where those give
--- nothing. Cached per map once read plainly.
local sizeCache = {}
local function mapYards(map)
    local c = sizeCache[map]
    if c then return c[1], c[2] end
    local M = _G.C_Map
    if type(M) ~= "table" then return nil end
    local W, H
    if type(M.GetWorldPosFromMapPos) == "function" and type(_G.CreateVector2D) == "function" then
        local top, left = worldAt(M, map, 0, 0)
        local bottom, right = worldAt(M, map, 1, 1)
        if top and bottom then W, H = left - right, top - bottom end
    end
    if not (W and H and W > 0 and H > 0) and type(M.GetMapWorldSize) == "function" then
        local ok, w, h = pcall(M.GetMapWorldSize, map)
        if ok and not isSecret(w) and not isSecret(h) and type(w) == "number" and type(h) == "number" then
            W, H = w, h
        end
    end
    if not (W and H and W > 0 and H > 0) then return nil end
    sizeCache[map] = { W, H }
    return W, H
end
ns.MapYards = mapYards

local function altDown()
    local f = _G.IsAltKeyDown
    if type(f) ~= "function" then return false end
    local ok, v = pcall(f)
    return ok and not isSecret(v) and v == true
end

-- ============================ drawing helpers (etn1) ============================

--- A circle mask on `parent`, laid over `over` when one is given; nil where the client has no mask textures.
local function circleMask(parent, over)
    if type(parent.CreateMaskTexture) ~= "function" then return nil end
    local ok, mask = pcall(parent.CreateMaskTexture, parent)
    if not ok or not mask then return nil end
    pcall(mask.SetTexture, mask, CIRCLE_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    if over then pcall(mask.SetAllPoints, mask, over) end
    return mask
end

local function maskWith(texture, mask)
    if mask then pcall(texture.AddMaskTexture, texture, mask) end
end

--- Put a piece (x, y) from the centre. Touched only on a change.
local function placeAt(frame, e, x, y)
    if x ~= e.lastX or y ~= e.lastY or not e.placed then
        e.placed, e.lastX, e.lastY = true, x, y
        e.tex:ClearAllPoints()
        e.tex:SetPoint("CENTER", frame, "CENTER", x, y)
    end
end

-- ============================ state ============================

local frame
local blips = {}      -- { tex, dx, dy, lastX, lastY, placed, w, h, offsets }
local nBlips = 0      -- blips in use this paint
local pointer         -- { tex, dx, dy, ... } the nearest hot cell
local hotList, hotKey -- the current map's hot cells and what they were built for
local hotSrc          -- the grid they were built from
local nearest         -- { px, py, W, H, d, hx, hy } the nearest hot cell, for the position it was found from
local drawn = {}      -- the grid the picture last drew: { src, n, grid }
local corners         -- { f, cellW, cellH, scale, offsets } the blips' corner offsets were last built for
local facing = 0      -- the last plain facing
local placedFacing    -- the facing the pieces were last placed for
local rimHot          -- the rim's current tint
local sinceTick = 0
local dimmed              -- the alpha's last state (nil: set it again)
local dockedYards         -- unified: the totem radar's yards to the rim (nil: the player's `yards`)
local docked, dockedScale -- the frame the radar sits on (nil: free) and its fitted scale, as last applied
local northUp             -- on a minimap that does not turn: the picture is north up
local baseAlpha = 1       -- MINIMAP_ALPHA on the minimap, else 1

local function setRim(hot)
    if not frame or rimHot == hot then return end
    rimHot = hot
    local c = hot and RIM_HOT or RIM_COLOR
    frame.rim:SetVertexColor(c[1], c[2], c[3], c[4])
    frame.hot:SetShown(hot)
end

local function clearPieces()
    for i = 1, nBlips do blips[i].tex:Hide() end
    nBlips = 0
    if pointer then pointer.tex:Hide(); pointer.dx = nil end
    if frame then frame.dist:SetText("") end
end

--- The radar's alpha: DIM, or full (times baseAlpha). Touched only on a change.
local function dim(on)
    if dimmed == on then return end
    dimmed = on
    frame:SetAlpha((on and DIM or 1) * baseAlpha)
end

--- The centre note ("no data yet", "no data for this map", "no position here"), or nil for the picture.
--- `dimOn`: the radar dims behind the note (no position, no data for the map); the note keeps its own alpha.
local function note(text, dimOn)
    if not frame then return end
    dim(dimOn == true)
    if text then
        clearPieces()
        setRim(false)
        frame.note:SetText(text)
        frame.note:Show()
        frame.arrow:Hide()
    else
        frame.note:Hide()
        frame.arrow:SetShown(not docked)
    end
end

local function viewFacing()
    if northUp then return 0 end
    local state, f = facingRead()
    if state == "plain" then facing = f end
    return facing
end

--- Put every piece where it is for a player facing `f`: the blips at their true spots, turned with it (the
--- circle cuts them), the pointer held inside the rim.
function R.Place(f)
    if not frame then return end
    local scale = RADIUS / R.Yards()
    local c = corners
    if nBlips > 0 and c and (c.f ~= f or c.scale ~= scale) then
        c.f, c.scale = f, scale
        c.offsets = R.Corners(c.cellW, c.cellH, f, scale)
    end
    for i = 1, nBlips do
        local e = blips[i]
        placeAt(frame, e, R.ToPlane(e.dx, e.dy, f, scale))
        if c and e.offsets ~= c.offsets and type(e.tex.SetVertexOffset) == "function" then
            e.offsets = c.offsets
            for k = 1, 4 do e.tex:SetVertexOffset(k, c.offsets[k][1], c.offsets[k][2]) end
        end
    end
    if pointer and pointer.dx then
        placeAt(frame, pointer, R.ToScreen(pointer.dx, pointer.dy, f, scale))
    end
    placedFacing = f
end

local function blipAt(i)
    local e = blips[i]
    if not e then
        local t = frame:CreateTexture(nil, "ARTWORK")
        t:SetColorTexture(1, 1, 1, 1) -- white, tinted by SetVertexColor
        -- Snapping off, as the map's squares: neighbouring cells share their edges.
        if type(t.SetSnapToPixelGrid) == "function" then t:SetSnapToPixelGrid(false) end
        if type(t.SetTexelSnappingBias) == "function" then t:SetTexelSnappingBias(0) end
        maskWith(t, frame.clip)
        e = { tex = t }
        blips[i] = e
    end
    return e
end

--- One paint: where the player is, the cells around, the nearest hot cell, the rim. Returns the state shown
--- ("ok" or the centre note) for the tests.
function R.Paint()
    local s = NAGDeathRadarSettings
    if not frame or type(s) ~= "table" then return end -- no settings yet (before this addon's ADDON_LOADED): nothing to draw from
    if not ns.data then local why = ns.NoDataText(); note(why); return why end
    local state, map, px, py = mapRead()
    if state ~= "plain" then note(NO_POSITION, true); return NO_POSITION end
    local src, N = ns.RadarGrid(map)
    if not src then note(ns.NO_MAP_DATA, true); return ns.NO_MAP_DATA end
    local W, H = mapYards(map)
    if not W then note(NO_POSITION, true); return NO_POSITION end
    note(nil)
    local ix, iy = ns.CellIndex(px, N), ns.CellIndex(py, N)
    local here = ix and iy and ns.Q(src, ix, iy) or 0
    setRim(s.rimTint and here / 100 >= s.hot)

    -- The picture's grid: the finest that fits MAX_BLIPS cells inside the rim, folded from `src`.
    local yards = R.Yards()
    local GRID = R.DrawGrid(N, W, H, yards, MAX_BLIPS)
    if drawn.src ~= src or drawn.n ~= GRID then
        drawn.src, drawn.n = src, GRID
        drawn.grid = GRID == N and src or ns.FoldToGrid(src, N, GRID)
    end
    local md = drawn.grid
    -- The cells within the rim: a window of cells around the player's, then the circle (a cell whose centre is
    -- within half its diagonal of the rim can show a corner inside it).
    local cellW, cellH = W / GRID, H / GRID
    local cx = min(GRID - 1, max(0, floor(px * GRID)))
    local cy = min(GRID - 1, max(0, floor(py * GRID)))
    local reach = yards + sqrt(cellW * cellW + cellH * cellH) / 2
    local rx, ry = ceil(reach / cellW) + 1, ceil(reach / cellH) + 1
    local found = {}
    local y0, y1 = cy - ry, cy + ry
    for x = max(0, cx - rx), min(GRID - 1, cx + rx) do
        local col = md[x]
        if col then
            for y, q in pairs(col) do -- a column's cells, not its rows: a small map's window is the whole grid
                if y >= y0 and y <= y1 and q / 100 >= s.thrLow then
                    local dx, dy = R.CellVector(px, py, x, y, W, H, GRID)
                    if dx * dx + dy * dy <= reach * reach then found[#found + 1] = { dx, dy, q } end
                end
            end
        end
    end
    if #found > MAX_BLIPS then
        table.sort(found, function(a, b) return a[3] > b[3] end)
    end
    local scale = RADIUS / yards
    local w, h = cellW * scale, cellH * scale
    if not corners or corners.cellW ~= cellW or corners.cellH ~= cellH then
        corners = { cellW = cellW, cellH = cellH } -- R.Place builds its offsets for the facing
    end
    local n = min(#found, MAX_BLIPS)
    for i = n + 1, nBlips do blips[i].tex:Hide() end
    for i = 1, n do
        local e, c = blipAt(i), found[i]
        e.dx, e.dy = c[1], c[2]
        if e.w ~= w or e.h ~= h then e.w, e.h = w, h; e.tex:SetSize(w, h) end
        local r, g, b, a = ns.Color(c[3] / 100, s)
        e.tex:SetVertexColor(r, g, b, a)
        e.tex:Show()
    end
    nBlips = n

    -- The nearest hot cell, at the rim when it is past it.
    local key = map .. ":" .. s.hot
    if hotKey ~= key or hotSrc ~= src then hotKey, hotSrc, hotList, nearest = key, src, R.HotCells(src, s.hot), nil end
    -- The scan of every hot cell runs again only when the player moves on (or the list or the map size changes).
    if not nearest or nearest.px ~= px or nearest.py ~= py or nearest.W ~= W or nearest.H ~= H then
        nearest = { px = px, py = py, W = W, H = H }
        nearest.d, nearest.hx, nearest.hy = R.NearestHot(hotList, px, py, W, H, N)
    end
    local d, hx, hy = nearest.d, nearest.hx, nearest.hy
    if d then
        pointer.dx, pointer.dy = hx, hy
        pointer.tex:Show()
        frame.dist:SetText(here / 100 >= s.hot and "danger: you stand in a hot zone"
            or ("danger %d yd"):format(floor(d + 0.5)))
    else
        pointer.dx = nil
        pointer.tex:Hide()
        frame.dist:SetText("")
    end
    R.Place(viewFacing())
    return "ok"
end

--- Yards from the centre to the rim now: the totem radar's while unified with it, else the player's setting.
function R.Yards()
    local s = NAGDeathRadarSettings
    return dockedYards or type(s) == "table" and s.yards or ns.defaults.yards
end

-- ============================ the frame ============================

local function onUpdate(_, elapsed)
    sinceTick = sinceTick + (elapsed or 0)
    if sinceTick >= TICK then
        sinceTick = 0
        local s = NAGDeathRadarSettings
        if type(s) ~= "table" then return end -- no settings yet (before this addon's ADDON_LOADED): nothing to draw from
        if s.dock ~= "free" then -- the totem radar shown, hidden, resized or moved to the minimap, Rotate
            -- Minimap switched: follow it
            local target, onMinimap, scale = dockOn(s)
            local up = onMinimap == true and not minimapTurns()
            if target ~= docked or scale ~= dockedScale or up ~= northUp then R.Refresh(s); return end
        end
        R.Paint()
        return
    end
    -- Between two paints the turn is followed every frame; nothing is touched unless the facing moved.
    local f = viewFacing()
    if f ~= placedFacing then R.Place(f) end
end
R.OnUpdate = onUpdate

local function savePosition()
    local s = NAGDeathRadarSettings
    if type(s) ~= "table" then return end -- no settings yet (before this addon's ADDON_LOADED): nothing to draw from
    local cx, cy = frame:GetCenter()
    local ux, uy = UIParent:GetCenter()
    local scale = frame:GetScale() -- the frame answers its centre in its own units; the place is kept in UIParent's
    if cx and cy and ux and uy then
        s.radarPos.x, s.radarPos.y = floor(cx * scale - ux + 0.5), floor(cy * scale - uy + 0.5)
    end
end

local function placeFrame(s)
    local target, onMinimap, scale, yards = dockOn(s)
    docked, dockedScale, dockedYards = target, scale, yards
    northUp = onMinimap == true and not minimapTurns()
    baseAlpha = onMinimap and MINIMAP_ALPHA or 1
    dimmed = nil -- the alpha is set again for the new base
    frame:ClearAllPoints()
    if target then
        -- A defined order (red review): one level over the target in its strata. On the totem radar that is over its
        -- frame (field, rim, reach circles), level with its on-radar totem icons and under its dock (level + 2).
        -- The radar stays mouse-off without Alt, so the target keeps its plain clicks and drag.
        local okS, strata = pcall(target.GetFrameStrata, target)
        local okL, level = pcall(target.GetFrameLevel, target)
        if okS and type(strata) == "string" then frame:SetFrameStrata(strata) end
        if okL and type(level) == "number" then frame:SetFrameLevel(level + 1) end
        frame:SetScale(scale)
        frame:SetPoint("CENTER", target, "CENTER", 0, 0)
    else
        frame:SetFrameStrata(FREE_STRATA)
        frame:SetFrameLevel(R.freeLevel or 1)
        frame:SetScale(s.scale)
        frame:SetPoint("CENTER", UIParent, "CENTER", s.radarPos.x / s.scale, s.radarPos.y / s.scale)
    end
end

--- The mouse only while Alt is held: clicks on the world under it go through. With Alt, a left-drag moves it
--- (unless locked) and a right-click opens the settings (out of combat).
function R.UpdateMouse()
    local s = NAGDeathRadarSettings
    if not frame or R.dragging or type(s) ~= "table" then return end -- no settings yet (before this addon's ADDON_LOADED): nothing to draw from
    local want = s.radar and s.mode == "circle" and altDown() or false
    if want ~= R.mouse then
        R.mouse = want
        frame:EnableMouse(want)
    end
end

local function stopDrag()
    if not R.dragging then return end
    R.dragging = nil
    pcall(frame.StopMovingOrSizing, frame)
    savePosition()
    if type(NAGDeathRadarSettings) == "table" then placeFrame(NAGDeathRadarSettings) end
    R.UpdateMouse()
end

--- The look: the ring and grid art (or none) and the frame fitted to what is drawn, so the drag box and the
--- screen clamp hold the whole ring.
function R.ApplyLook(s)
    if not frame then return end
    local ring = RINGS[s.ring] or RINGS[1]
    local artSize = (RADIUS + BORDER / 2) / ring.hole
    frame.art:SetTexture(MEDIA .. ring.file)
    frame.art:SetSize(artSize, artSize)
    frame.grid:SetTexture(MEDIA .. (GRIDS[s.grid] or GRIDS[1]))
    local art = s.art and not docked -- docked, the ring is the minimap's or the totem radar's
    local own = docked == nil or docked == _G.Minimap -- unified: the totem radar draws the rim and the field
    frame.art:SetShown(art)
    frame.grid:SetShown(art)
    frame.rim:SetShown(own)
    frame.field:SetShown(own)
    frame.arrow:SetShown(not docked and not frame.note:IsShown())
    local edge = art and artSize * ring.outer or RADIUS
    frame:SetSize(edge * 2, edge * 2)
    local hot = art and (RADIUS + BORDER / 2) / HOT_INNER or RADIUS / HOT_OUTER
    frame.hot:SetSize(hot, hot)
    -- Unified, no distance line: it would sit on the totem radar's dock icons (the pointer stays at the rim).
    frame.dist:SetShown(not (docked and docked ~= _G.Minimap))
    frame.dist:ClearAllPoints()
    frame.dist:SetPoint("TOP", frame, "CENTER", 0, -edge - 2)
end

--- A modifier change or a leave hides the tooltip only when it is the radar's own, never another owner's.
local function hideTooltip()
    if ns.TooltipOwnedBy(frame) then GameTooltip:Hide() end
end

local function showTooltip()
    if not altDown() or ns.InCombat() then return end
    GameTooltip:SetOwner(frame, "ANCHOR_TOP")
    GameTooltip:AddLine("NAG Death Radar")
    GameTooltip:AddLine(ns.StatusLine(), 1, 1, 1)
    GameTooltip:AddLine("Right-click: menu (minimap, totem radar, settings)", 1, 1, 1)
    GameTooltip:AddLine("Drag: move" .. (type(NAGDeathRadarSettings) == "table" and NAGDeathRadarSettings.locked and " (locked: /ndr lock)" or ""), 1, 1, 1)
    GameTooltip:Show()
end

--- A region that keeps its own alpha whatever the radar's: true when the client has SetIgnoreParentAlpha.
local function ownAlpha(r)
    return type(r.SetIgnoreParentAlpha) == "function" and pcall(r.SetIgnoreParentAlpha, r, true) or false
end

--- Build the frame once.
function R.Init()
    if frame then return end
    local size = RADIUS * 2
    frame = CreateFrame("Frame", "NAGDeathRadarFrame", UIParent)
    frame:Hide()
    frame:SetSize(size, size)
    frame:SetClampedToScreen(true)
    R.freeLevel = frame:GetFrameLevel()
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    -- The radar's circle: the field and every blip are cut by it.
    local clip = circleMask(frame)
    if clip then
        clip:SetSize(RADIUS * 2, RADIUS * 2)
        clip:SetPoint("CENTER", frame, "CENTER", 0, 0)
    end
    frame.clip = clip
    -- The plain rim (the totem radar's): the hot ring's band tinted black, its inner edge BORDER inside the
    -- field's edge, the radar's circle cutting it at the edge. Over the field and the grid, under the art.
    local rim = frame:CreateTexture(nil, "BACKGROUND", nil, 3)
    local rimSize = (RADIUS - BORDER) / HOT_INNER
    rim:SetSize(rimSize, rimSize)
    rim:SetPoint("CENTER", frame, "CENTER", 0, 0)
    rim:SetTexture(MEDIA .. HOT_RING)
    rim:SetVertexColor(RIM_COLOR[1], RIM_COLOR[2], RIM_COLOR[3], RIM_COLOR[4])
    maskWith(rim, clip)
    frame.rim = rim
    local field = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    field:SetSize(RADIUS * 2, RADIUS * 2)
    field:SetPoint("CENTER", frame, "CENTER", 0, 0)
    field:SetColorTexture(0, 0, 0, FIELD_ALPHA)
    maskWith(field, clip)
    frame.field = field
    local grid = frame:CreateTexture(nil, "BACKGROUND", nil, 2)
    grid:SetSize(RADIUS / GRID_DISC, RADIUS / GRID_DISC)
    grid:SetPoint("CENTER", frame, "CENTER", 0, 0)
    grid:SetAlpha(0.8)
    maskWith(grid, clip)
    frame.grid = grid
    -- The ring art over the rim; its hole just inside the plain ring (R.ApplyLook sets the file and the size).
    local art = frame:CreateTexture(nil, "OVERLAY", nil, 0)
    art:SetPoint("CENTER", frame, "CENTER", 0, 0)
    frame.art = art
    -- The hot ring over the art (R.ApplyLook sizes it, setRim shows it).
    local hotRing = frame:CreateTexture(nil, "OVERLAY", nil, 1)
    hotRing:SetPoint("CENTER", frame, "CENTER", 0, 0)
    hotRing:SetTexture(MEDIA .. HOT_RING)
    hotRing:SetVertexColor(HOT_COLOR[1], HOT_COLOR[2], HOT_COLOR[3], HOT_COLOR[4])
    hotRing:Hide()
    frame.hot = hotRing
    -- The player: the facing is up, so the arrow never turns.
    local arrow = frame:CreateTexture(nil, "OVERLAY", nil, 2)
    arrow:SetSize(ARROW_SIZE, ARROW_SIZE)
    arrow:SetPoint("CENTER", frame, "CENTER", 0, 0)
    arrow:SetTexture(ARROW)
    frame.arrow = arrow
    -- The nearest hot cell's marker: a red disc with a dark edge.
    local mark = frame:CreateTexture(nil, "OVERLAY", nil, 3)
    mark:SetSize(POINTER, POINTER)
    mark:SetTexture(DISC)
    mark:SetVertexColor(1, 0.15, 0.1, 1)
    mark:Hide()
    pointer = { tex = mark }
    -- The texts: the centre note and the distance line under the ring.
    local noteText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    noteText:SetPoint("CENTER", frame, "CENTER", 0, 0)
    noteText:SetWidth(RADIUS * 2 - 8)
    ownAlpha(noteText) -- readable while the radar is dimmed
    noteText:Hide()
    frame.note = noteText
    local dist = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    dist:SetText("")
    frame.dist = dist

    frame:SetScript("OnDragStart", function()
        if type(NAGDeathRadarSettings) ~= "table" or NAGDeathRadarSettings.locked or docked or not altDown() then return end
        frame:StartMoving()
        R.dragging = true
    end)
    frame:SetScript("OnDragStop", stopDrag)
    frame:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" and altDown() and not ns.InCombat() then R.ShowMenu() end
    end)
    frame:SetScript("OnEnter", showTooltip)
    frame:SetScript("OnLeave", hideTooltip)
    frame:SetScript("OnEvent", function(_, event)
        if event == "MODIFIER_STATE_CHANGED" then
            if R.dragging and not altDown() then stopDrag() end
            if not altDown() then hideTooltip() end
            R.UpdateMouse()
        end
    end)
    frame:RegisterEvent("MODIFIER_STATE_CHANGED")
    -- After the drag scripts: setting a mouse script turns the frame's mouse on.
    frame:EnableMouse(false)
    R.mouse = false
    ns.RadarFrame = frame
end

--- Apply the settings: size, place, shown, and the OnUpdate only while shown with data.
function R.Refresh(s)
    if not frame then return end
    if R.dragging then stopDrag() end
    placeFrame(s)
    R.ApplyLook(s)
    hotKey = nil
    local shown = s.radar and s.mode == "circle"
    frame:SetShown(shown)
    local run = shown and ns.data ~= nil
    frame:SetScript("OnUpdate", run and onUpdate or nil)
    if not ns.data then
        note(ns.NoDataText()) -- full alpha: nothing to dim for, the note is the whole radar
    elseif run then
        sinceTick = 0
        R.Paint()
    end
    R.UpdateMouse()
end

-- ============================ the menu ============================

--- Alt + right-click: the radar's menu through the client's MenuUtil (every target client has the Menu API, see
--- overlay.lua); the settings panel where it is missing or fails.
function R.ShowMenu()
    local MU, s = _G.MenuUtil, NAGDeathRadarSettings
    if type(s) ~= "table" then return end -- no settings yet (before this addon's ADDON_LOADED): nothing to draw from
    local function dockTo(where)
        return function()
            s.dock = s.dock == where and "free" or where
            ns.Apply()
        end
    end
    local function toggle(key)
        return function() s[key] = not s[key]; ns.Apply() end
    end
    local ok = type(MU) == "table" and type(MU.CreateContextMenu) == "function" and pcall(MU.CreateContextMenu, frame,
        function(_, root)
            root:CreateTitle("NAG Death Radar")
            root:CreateCheckbox("Attach to the minimap", function() return s.dock == "minimap" end, dockTo("minimap"))
            if s.dock == "totem" or totemFrame() then
                root:CreateCheckbox("Unify with the totem radar (one ring)", function() return s.dock == "totem" end,
                    dockTo("totem"))
            end
            root:CreateCheckbox("Ring and grid art", function() return s.art end, toggle("art"))
            root:CreateCheckbox("Red rim inside a danger zone", function() return s.rimTint end, toggle("rimTint"))
            root:CreateCheckbox("Lock in place", function() return s.locked end, toggle("locked"))
            root:CreateButton("Settings...", function() if ns.OpenPanel then ns.OpenPanel() end end)
            root:CreateButton("Hide (/ndr show brings it back)", function() s.radar = false; ns.Apply() end)
        end)
    if not ok and ns.OpenPanel then ns.OpenPanel() end
    return ok
end

-- For the tests.
function R.BlipCount() return nBlips end
function R.Pointer() return pointer end
function R.Blip(i) return blips[i] end
function R.RimHot() return rimHot == true end
