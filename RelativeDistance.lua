-- VECTRIC LUA SCRIPT
-- ============================================================
--  RelativeDistance Gadget  v2.0
--  Select 1 or 2 vectors:
--    1 vector  -> positions it relative to material edges
--    2 vectors -> positions 2nd relative to 1st
--
--  Compatible with: VCarve Pro V9+
--  Author: Dennis Ward
-- ============================================================

require "strict"

VECTRIC_APP_DATA_FOLDER               = "VCarve Pro"
VECTRIC_GADGET_WORKS_WITH_VERSIONS_ABOVE = 9.0

local g_job       = nil
local g_tgt_obj   = nil
local g_orig_x    = 0
local g_orig_y    = 0
local g_ref_snaps = {}   -- all ref snap points
local g_tgt_snaps = {}   -- all tgt snap points

-- Currently selected snap point for ref and tgt
-- Set by either the grid buttons OR the node dropdown
local g_ref_snap  = nil
local g_tgt_snap  = nil
-- Track which mode is active: "bbox" or "node"
local g_ref_mode     = "bbox"
local g_tgt_mode     = "bbox"
-- Track last active bbox key for each
local g_ref_bbox_key = "tl"
local g_tgt_bbox_key = "tl" 

-- ── Snap point tables ─────────────────────────────────────────
local CELL_KEYS = {"tl","tc","tr","ml","mc","mr","bl","bc","br"}

local BBOX_LABEL = {
    tl="BBox Top-Left",   tc="BBox Top-Center", tr="BBox Top-Right",
    ml="BBox Mid-Left",   mc="BBox Center",      mr="BBox Mid-Right",
    bl="BBox Bot-Left",   bc="BBox Bot-Center",  br="BBox Bot-Right",
}

local LABEL_CELL = {}
for k, v in pairs(BBOX_LABEL) do LABEL_CELL[v] = k end

-- Grid key to index in the first 9 snap points (works for both BBox and Material)
local CELL_IDX = {
    tl=1, tc=2, tr=3,
    ml=4, mc=5, mr=6,
    bl=7, bc=8, br=9,
}

-- ── Helpers ───────────────────────────────────────────────────
local function GetSnapPoints(cad_obj, mat_w, mat_h, include_material)
    local pts = {}
    local bb  = cad_obj:GetBoundingBox()
    local mnx, mny, mxx, mxy = bb.MinX, bb.MinY, bb.MaxX, bb.MaxY
    local cx, cy = (mnx+mxx)/2, (mny+mxy)/2

    local function add(lbl, x, y)
        table.insert(pts, {label=lbl, x=x, y=y})
    end

    add("BBox Top-Left",    mnx, mxy)
    add("BBox Top-Center",  cx,  mxy)
    add("BBox Top-Right",   mxx, mxy)
    add("BBox Mid-Left",    mnx, cy)
    add("BBox Center",      cx,  cy)
    add("BBox Mid-Right",   mxx, cy)
    add("BBox Bot-Left",    mnx, mny)
    add("BBox Bot-Center",  cx,  mny)
    add("BBox Bot-Right",   mxx, mny)

    -- Try GetContour (works for vcCadContour)
    local ok, contour = pcall(function() return cad_obj:GetContour() end)
    if ok and contour and contour.Count and contour.Count > 0 then
        local nmax  = math.min(contour.Count, 50)
        local c_pos = contour:GetHeadPosition()
        local n = 0
        local last_span = nil
        local first_x, first_y = nil, nil
        while c_pos ~= nil and n < nmax do
            local span
            span, c_pos = contour:GetNext(c_pos)
            n = n + 1
            local ok_pt, pt = pcall(function() return span.StartPoint2D end)
            if ok_pt and pt then
                add(string.format("Node %d (%.4f, %.4f)", n, pt.X, pt.Y), pt.X, pt.Y)
                if first_x == nil then first_x = pt.X; first_y = pt.Y end
            end
            last_span = span
        end
        -- Add end point of last span only if different from first node (open polyline)
        if last_span then
            local ok_ep, ep = pcall(function() return last_span.EndPoint2D end)
            if ok_ep and ep then
                local dist = math.sqrt((ep.X - first_x)^2 + (ep.Y - first_y)^2)
                if dist > 1e-6 then
                    n = n + 1
                    add(string.format("Node %d (%.4f, %.4f)", n, ep.X, ep.Y), ep.X, ep.Y)
                end
            end
        end
    else
        -- Try CastCadObjectToCadPolyline for polylines
        local ok2, poly = pcall(function() return CastCadObjectToCadPolyline(cad_obj) end)
        if ok2 and poly then
            local ok3, contour2 = pcall(function() return poly:GetContour() end)
            if ok3 and contour2 and contour2.Count and contour2.Count > 0 then
                local nmax  = math.min(contour2.Count, 50)
                local c_pos = contour2:GetHeadPosition()
                local n = 0
                while c_pos ~= nil and n < nmax do
                    local span
                    span, c_pos = contour2:GetNext(c_pos)
                    n = n + 1
                    local pt = span.StartPoint2D
                    add(string.format("Node %d (%.4f, %.4f)", n, pt.X, pt.Y), pt.X, pt.Y)
                end
            end
        end
    end

    if include_material then
        add("Material Top-Left",   0,       mat_h)
        add("Material Top-Center", mat_w/2, mat_h)
        add("Material Top-Right",  mat_w,   mat_h)
        add("Material Mid-Left",   0,       mat_h/2)
        add("Material Center",     mat_w/2, mat_h/2)
        add("Material Mid-Right",  mat_w,   mat_h/2)
        add("Material Bot-Left",   0,       0)
        add("Material Bot-Center", mat_w/2, 0)
        add("Material Bot-Right",  mat_w,   0)
    end

    return pts
end

local function GetMaterialSnapPoints(mat_w, mat_h)
    return {
        {label="Material Top-Left",   x=0,       y=mat_h},
        {label="Material Top-Center", x=mat_w/2, y=mat_h},
        {label="Material Top-Right",  x=mat_w,   y=mat_h},
        {label="Material Mid-Left",   x=0,       y=mat_h/2},
        {label="Material Center",     x=mat_w/2, y=mat_h/2},
        {label="Material Mid-Right",  x=mat_w,   y=mat_h/2},
        {label="Material Bot-Left",   x=0,       y=0},
        {label="Material Bot-Center", x=mat_w/2, y=0},
        {label="Material Bot-Right",  x=mat_w,   y=0},
    }
end

local function FindSnapByLabel(snaps, label)
    for _, p in ipairs(snaps) do
        if p.label == label then return p end
    end
    return nil
end

-- ── Graphic helpers ───────────────────────────────────────────
local function UpdateGrid(dialog, prefix, active_key)
    for _, key in ipairs(CELL_KEYS) do
        local lbl_id = "lbl_" .. prefix .. "_" .. key
        dialog:UpdateLabelField(lbl_id, key == active_key and "X" or " ")
    end
end

local function ClearGrid(dialog, prefix)
    for _, key in ipairs(CELL_KEYS) do
        dialog:UpdateLabelField("lbl_" .. prefix .. "_" .. key, " ")
    end
end

local function ShowBBoxMode(dialog, prefix)
    dialog:SetInnerHtml(prefix .. "GridPanel", MakeGrid(prefix))
    dialog:SetInnerHtml(prefix .. "NodePanel", "")
    dialog:SetInnerHtml(prefix .. "TabBBox", '<BUTTON CLASS="LuaButton" ID="' .. prefix .. 'TabBBox" type=button style="' .. TAB_BBOX_ON .. '">BBox</BUTTON>')
    dialog:SetInnerHtml(prefix .. "TabNode", '<BUTTON CLASS="LuaButton" ID="' .. prefix .. 'TabNode" type=button style="' .. TAB_NODE_OFF .. '">Node</BUTTON>')
end

local function ShowNodeMode(dialog, prefix, snaps)
    local drop = '<select id="' .. prefix .. 'Node" name="' .. prefix .. 'Node" class="LuaSelector" style="width:100%;"><option value="1">- Node -</option>'
    for _, p in ipairs(snaps) do
        if string.sub(p.label, 1, 4) ~= "BBox" then
            drop = drop .. '<option>' .. p.label .. '</option>'
        end
    end
    drop = drop .. '</select>'
    dialog:SetInnerHtml(prefix .. "NodePanel", drop)
    dialog:SetInnerHtml(prefix .. "GridPanel", "")
    dialog:SetInnerHtml(prefix .. "TabBBox", '<BUTTON CLASS="LuaButton" ID="' .. prefix .. 'TabBBox" type=button style="' .. TAB_BBOX_OFF .. '">BBox</BUTTON>')
    dialog:SetInnerHtml(prefix .. "TabNode", '<BUTTON CLASS="LuaButton" ID="' .. prefix .. 'TabNode" type=button style="' .. TAB_NODE_ON .. '">Node</BUTTON>')
end


-- ── Update dX/dY fields ───────────────────────────────────────
local function UpdateFields(dialog)
    if g_ref_snap and g_tgt_snap then
        local dx = g_tgt_snap.x - g_ref_snap.x
        local dy = g_tgt_snap.y - g_ref_snap.y
        dialog:UpdateTextField("DesiredDX", string.format("%.4f", dx))
        dialog:UpdateTextField("DesiredDY", string.format("%.4f", dy))
    end
end

-- ── Move target ───────────────────────────────────────────────
local function DoMove(dialog, dx, dy)
    if not (g_ref_snap and g_tgt_snap) then
        dialog:SetInnerHtml("StatusMsg", "Select a snap point for both Reference and Target.")
        return true
    end

    local move_x = dx - (g_tgt_snap.x - g_ref_snap.x)
    local move_y = dy - (g_tgt_snap.y - g_ref_snap.y)

    if math.abs(move_x) < 1e-9 and math.abs(move_y) < 1e-9 then
        dialog:SetInnerHtml("StatusMsg", "No change needed.")
        return true
    end

    g_tgt_obj:Transform(TranslationMatrix2D(Vector2D(move_x, move_y)))
    g_job:Refresh2DView()

    -- Rebuild tgt snaps
    local mb = MaterialBlock()
    g_tgt_snaps = GetSnapPoints(g_tgt_obj, mb.Width, mb.Height, false)

    -- Update selected tgt snap to new position
    if g_tgt_snap then
        local new_snap = FindSnapByLabel(g_tgt_snaps, g_tgt_snap.label)
        if new_snap then
            g_tgt_snap = new_snap
        else
            -- Node label changed (coords in name) - move by same offset
            g_tgt_snap = {label=g_tgt_snap.label, x=g_tgt_snap.x+move_x, y=g_tgt_snap.y+move_y}
        end
    end

    local bb = g_tgt_obj:GetBoundingBox()
    dialog:SetInnerHtml("StatusMsg",
        string.format("Moved. Object: [%.3f, %.3f  to  %.3f, %.3f]",
            bb.MinX, bb.MinY, bb.MaxX, bb.MaxY))
    return true
end

-- ── Grid cell clicked ─────────────────────────────────────────
local function OnGridClick(dialog, prefix, key)
    -- Grid is only active in bbox mode
    local mode = (prefix == "Ref") and g_ref_mode or g_tgt_mode
    if mode ~= "bbox" then return end

    local idx = CELL_IDX[key]
    if not idx then return end

    local snaps = (prefix == "Ref") and g_ref_snaps or g_tgt_snaps
    local snap = snaps[idx]
    if not snap then return end

    if prefix == "Ref" then
        g_ref_snap = snap
        g_ref_bbox_key = key
    else
        g_tgt_snap = snap
        g_tgt_bbox_key = key
    end

    UpdateGrid(dialog, prefix, key)
    UpdateFields(dialog)
    dialog:SetInnerHtml("StatusMsg", "&nbsp;")
end

-- ── Catch-all for grid cell buttons ──────────────────────────
function OnLuaButton_XXXX(button_id, dialog)
    local prefix, key = string.match(button_id, "^(Ref)_(%a%a)$")
    if not prefix then
        prefix, key = string.match(button_id, "^(Tgt)_(%a%a)$")
    end
    if prefix and key then
        OnGridClick(dialog, prefix, key)
    end
    return true
end

-- ── Node dropdown changed ─────────────────────────────────────
function OnLuaSelector_RefNode(dialog)
    local label = dialog:GetDropDownListValue("RefNode")
    if label == "- BBox -" or label == "- Material BBox -" then
        -- Activate bbox mode - restore last grid selection
        g_ref_mode = "bbox"
        UpdateGrid(dialog, "Ref", g_ref_bbox_key)
        local snap = g_ref_snaps[CELL_IDX[g_ref_bbox_key]]
        if snap then
            g_ref_snap = snap
            UpdateFields(dialog)
        end
        dialog:SetInnerHtml("StatusMsg", "&nbsp;")
        return true
    end
    local snap = FindSnapByLabel(g_ref_snaps, label)
    if snap then
        g_ref_snap = snap
        g_ref_mode = "node"
        ClearGrid(dialog, "Ref")
        UpdateFields(dialog)
        dialog:SetInnerHtml("StatusMsg", "&nbsp;")
    end
    return true
end

function OnLuaSelector_TgtNode(dialog)
    local label = dialog:GetDropDownListValue("TgtNode")
    if label == "- BBox -" or label == "- Material BBox -" then
        g_tgt_mode = "bbox"
        UpdateGrid(dialog, "Tgt", g_tgt_bbox_key)
        local snap = g_tgt_snaps[CELL_IDX[g_tgt_bbox_key]]
        if snap then
            g_tgt_snap = snap
            UpdateFields(dialog)
        end
        dialog:SetInnerHtml("StatusMsg", "&nbsp;")
        return true
    end
    local snap = FindSnapByLabel(g_tgt_snaps, label)
    if snap then
        g_tgt_snap = snap
        g_tgt_mode = "node"
        ClearGrid(dialog, "Tgt")
        UpdateFields(dialog)
        dialog:SetInnerHtml("StatusMsg", "&nbsp;")
    end
    return true
end


-- ── Apply ─────────────────────────────────────────────────────
function OnLuaButton_ApplyTrigger(dialog)
    local dx = tonumber(dialog:GetTextField("DesiredDX"))
    local dy = tonumber(dialog:GetTextField("DesiredDY"))
    if not dx or not dy then
        dialog:SetInnerHtml("StatusMsg", "Enter valid dX and dY values.")
        return true
    end
    DoMove(dialog, dx, dy)
    return true
end

-- ── Revert ────────────────────────────────────────────────────
function OnLuaButton_RevertButton(dialog)
    local bb = g_tgt_obj:GetBoundingBox()
    local move_x = g_orig_x - bb.MinX
    local move_y = g_orig_y - bb.MinY

    if math.abs(move_x) < 1e-9 and math.abs(move_y) < 1e-9 then
        dialog:SetInnerHtml("StatusMsg", "Already at original position.")
        return true
    end

    g_tgt_obj:Transform(TranslationMatrix2D(Vector2D(move_x, move_y)))
    g_job:Refresh2DView()
    dialog:SetInnerHtml("StatusMsg", "Reverted. Click Close to exit.")
    return true
end

-- ── Main ─────────────────────────────────────────────────────
function main(script_path)
    g_job = VectricJob()
    if not g_job.Exists then
        DisplayMessageBox("Please open a VCarve job first.")
        return false
    end

    local sel = g_job.Selection
    if sel.IsEmpty then
        DisplayMessageBox(
            "Please select 1 or 2 vectors:\n" ..
            "  1 vector  = position relative to material\n" ..
            "  2 vectors = position 2nd relative to 1st")
        return false
    end

    local vecs = {}
    local pos  = sel:GetHeadPosition()
    while pos ~= nil and #vecs < 2 do
        local obj
        obj, pos = sel:GetNext(pos)
        local c = obj.ClassName
        if c == "vcCadContour" or c == "vcCadObjectGroup" or c == "vcCadPolyline" then
            table.insert(vecs, obj)
        end
    end

    if #vecs < 1 then
        DisplayMessageBox("No valid vectors found in selection.")
        return false
    end

    local mb    = MaterialBlock()
    local mat_w = mb.Width
    local mat_h = mb.Height

    local ref_obj = nil
    local ref_is_material = false

    if #vecs == 1 then
        g_tgt_obj       = vecs[1]
        g_ref_snaps     = GetMaterialSnapPoints(mat_w, mat_h)
        g_tgt_snaps     = GetSnapPoints(g_tgt_obj, mat_w, mat_h, false)
        ref_is_material = true
    else
        ref_obj     = vecs[1]
        g_tgt_obj   = vecs[2]
        g_ref_snaps = GetSnapPoints(ref_obj, mat_w, mat_h, false)
        g_tgt_snaps = GetSnapPoints(g_tgt_obj, mat_w, mat_h, false)
    end

    -- Default selections: BBox Top-Left (index 1)
    g_ref_snap = g_ref_snaps[1]
    g_tgt_snap = g_tgt_snaps[1]
    g_ref_mode     = "bbox"
    g_tgt_mode     = "bbox"
    g_ref_bbox_key = "tl"
    g_tgt_bbox_key = "tl" 

    local orig_bb = g_tgt_obj:GetBoundingBox()
    g_orig_x = orig_bb.MinX
    g_orig_y = orig_bb.MinY

    local init_dx = g_tgt_snap.x - g_ref_snap.x
    local init_dy = g_tgt_snap.y - g_ref_snap.y

    local html_path = "file:" .. script_path .. "\\RelativeDistance.html"
    local dialog = HTML_Dialog(false, html_path, 480, 440, "Relative Distance")

    dialog:AddLabelField("StatusMsg", "Select Reference and Object snap points, set dX and dY, then click Apply.")

    -- Register grid cell label spans, default tl highlighted
    for _, key in ipairs(CELL_KEYS) do
        dialog:AddLabelField("lbl_Ref_" .. key, key == "tl" and "X" or " ")
        dialog:AddLabelField("lbl_Tgt_" .. key, key == "tl" and "X" or " ")
    end



    -- Node dropdowns
    if ref_is_material then
        dialog:AddDropDownList("RefNode", "- Material BBox -")
        dialog:AddDropDownListValue("RefNode", "- Material BBox -")
    else
        dialog:AddDropDownList("RefNode", "- BBox -")
        dialog:AddDropDownListValue("RefNode", "- BBox -")
        for _, p in ipairs(g_ref_snaps) do
            if string.sub(p.label, 1, 4) ~= "BBox" then
                dialog:AddDropDownListValue("RefNode", p.label)
            end
        end
    end

    dialog:AddDropDownList("TgtNode", "- BBox -")
    dialog:AddDropDownListValue("TgtNode", "- BBox -")
    for _, p in ipairs(g_tgt_snaps) do
        if string.sub(p.label, 1, 4) ~= "BBox" then
            dialog:AddDropDownListValue("TgtNode", p.label)
        end
    end

    dialog:AddTextField("DesiredDX", string.format("%.4f", init_dx))
    dialog:AddTextField("DesiredDY", string.format("%.4f", init_dy))

    dialog:ShowDialog()

    g_job     = nil
    g_tgt_obj = nil
    return true
end