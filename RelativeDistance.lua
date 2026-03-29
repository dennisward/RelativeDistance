-- VECTRIC LUA SCRIPT
-- ============================================================
--  VectorPosition Gadget  v1.0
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
local g_units     = "in"
local g_orig_x    = 0
local g_orig_y    = 0
local g_ref_snaps = {}
local g_tgt_snaps = {}

local function Fmt(v)
    return string.format("%.4f %s", v, g_units)
end

-- ── Snap points including material ───────────────────────────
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

    local ok, contour = pcall(function() return cad_obj:GetContour() end)
    if ok and contour then
        local nmax  = math.min(contour.Count, 50)
        local c_pos = contour:GetHeadPosition()
        local n = 0
        while c_pos ~= nil and n < nmax do
            local span
            span, c_pos = contour:GetNext(c_pos)
            n = n + 1
            local pt = span.StartPoint2D
            add(string.format("Node %d (%.4f, %.4f)", n, pt.X, pt.Y), pt.X, pt.Y)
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

-- ── Material-only snap points (for single-vector reference) ──
local function GetMaterialSnapPoints(mat_w, mat_h)
    local pts = {}
    local function add(lbl, x, y)
        table.insert(pts, {label=lbl, x=x, y=y})
    end
    add("Material Top-Left",   0,       mat_h)
    add("Material Top-Center", mat_w/2, mat_h)
    add("Material Top-Right",  mat_w,   mat_h)
    add("Material Mid-Left",   0,       mat_h/2)
    add("Material Center",     mat_w/2, mat_h/2)
    add("Material Mid-Right",  mat_w,   mat_h/2)
    add("Material Bot-Left",   0,       0)
    add("Material Bot-Center", mat_w/2, 0)
    add("Material Bot-Right",  mat_w,   0)
    return pts
end

local function FindSnap(snaps, label)
    for _, p in ipairs(snaps) do
        if p.label == label then return p end
    end
    return snaps[1]
end

local function GetCurrentSnaps(dialog)
    local rp = FindSnap(g_ref_snaps, dialog:GetDropDownListValue("RefSnap"))
    local tp = FindSnap(g_tgt_snaps, dialog:GetDropDownListValue("TgtSnap"))
    return rp, tp
end

local function UpdateDisplay(dialog, rp, tp)
    local dx = tp.x - rp.x
    local dy = tp.y - rp.y
    dialog:UpdateTextField("DesiredDX", string.format("%.4f", dx))
    dialog:UpdateTextField("DesiredDY", string.format("%.4f", dy))
end

local function DoMove(dialog, dx, dy)
    local rp, tp = GetCurrentSnaps(dialog)
    local move_x = dx - (tp.x - rp.x)
    local move_y = dy - (tp.y - rp.y)

    if math.abs(move_x) < 1e-9 and math.abs(move_y) < 1e-9 then
        dialog:SetInnerHtml("StatusMsg", "No change needed.")
        return true
    end

    -- Remember which snap indices are selected before rebuilding
    local ref_label = dialog:GetDropDownListValue("RefSnap")
    local tgt_label = dialog:GetDropDownListValue("TgtSnap")
    local ref_idx = 1
    local tgt_idx = 1
    for i, p in ipairs(g_ref_snaps) do
        if p.label == ref_label then ref_idx = i break end
    end
    for i, p in ipairs(g_tgt_snaps) do
        if p.label == tgt_label then tgt_idx = i break end
    end

    g_tgt_obj:Transform(TranslationMatrix2D(Vector2D(move_x, move_y)))
    g_job:Refresh2DView()

    local mb = MaterialBlock()
    g_tgt_snaps = GetSnapPoints(g_tgt_obj, mb.Width, mb.Height, false)

    -- Use same indices to get updated snap coords
    local rp2 = g_ref_snaps[ref_idx] or g_ref_snaps[1]
    local tp2  = g_tgt_snaps[tgt_idx] or g_tgt_snaps[1]
    UpdateDisplay(dialog, rp2, tp2)

    local bb = g_tgt_obj:GetBoundingBox()
    dialog:SetInnerHtml("StatusMsg",
        string.format("Moved. Target: [%.3f, %.3f  to  %.3f, %.3f]",
            bb.MinX, bb.MinY, bb.MaxX, bb.MaxY))
    return true
end

-- ── Selector callbacks ────────────────────────────────────────
function OnLuaSelector_RefSnap(dialog)
    local rp, tp = GetCurrentSnaps(dialog)
    UpdateDisplay(dialog, rp, tp)
    dialog:SetInnerHtml("StatusMsg", "&nbsp;")
    return true
end

function OnLuaSelector_TgtSnap(dialog)
    local rp, tp = GetCurrentSnaps(dialog)
    UpdateDisplay(dialog, rp, tp)
    dialog:SetInnerHtml("StatusMsg", "&nbsp;")
    return true
end

-- ── Button callbacks ──────────────────────────────────────────
function OnLuaButton_ApplyTrigger(dialog)
    local dx = tonumber(dialog:GetTextField("DesiredDX"))
    local dy = tonumber(dialog:GetTextField("DesiredDY"))
    if not dx or not dy then
        dialog:SetInnerHtml("StatusMsg", "Enter valid dX and dY values.")
        return true
    end
    return DoMove(dialog, dx, dy)
end


function OnLuaButton_RevertButton(dialog)
    local bb = g_tgt_obj:GetBoundingBox()
    local move_x = g_orig_x - bb.MinX
    local move_y = g_orig_y - bb.MinY

    if math.abs(move_x) < 1e-9 and math.abs(move_y) < 1e-9 then
        dialog:SetInnerHtml("StatusMsg", "Already at original position.")
        return true
    end

    local ref_label = dialog:GetDropDownListValue("RefSnap")
    local tgt_label = dialog:GetDropDownListValue("TgtSnap")
    local ref_idx = 1
    local tgt_idx = 1
    for i, p in ipairs(g_ref_snaps) do
        if p.label == ref_label then ref_idx = i break end
    end
    for i, p in ipairs(g_tgt_snaps) do
        if p.label == tgt_label then tgt_idx = i break end
    end

    g_tgt_obj:Transform(TranslationMatrix2D(Vector2D(move_x, move_y)))
    g_job:Refresh2DView()

    local mb = MaterialBlock()
    g_tgt_snaps = GetSnapPoints(g_tgt_obj, mb.Width, mb.Height, false)

    local rp = g_ref_snaps[ref_idx] or g_ref_snaps[1]
    local tp  = g_tgt_snaps[tgt_idx] or g_tgt_snaps[1]
    UpdateDisplay(dialog, rp, tp)
    dialog:SetInnerHtml("StatusMsg", "Reverted to original position.")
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

    -- Collect up to 2 selected vectors
    local vecs = {}
    local pos  = sel:GetHeadPosition()
    while pos ~= nil and #vecs < 2 do
        local obj
        obj, pos = sel:GetNext(pos)
        local c = obj.ClassName
        if c == "vcCadContour" or c == "vcCadObjectGroup" then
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
    g_units     = mb.InMM and "mm" or "in"

    local ref_label = ""
    local tgt_label = ""
    local ref_default_idx = 1
    local tgt_default_idx = 1  -- First Entry

    if #vecs == 1 then
        -- Single vector: reference = material, target = the vector
        g_tgt_obj   = vecs[1]
        g_ref_snaps = GetMaterialSnapPoints(mat_w, mat_h)
        g_tgt_snaps = GetSnapPoints(g_tgt_obj, mat_w, mat_h, false)
        ref_label   = string.format("Material  [0, 0  to  %.3f, %.3f]", mat_w, mat_h)
        local tgt_bb = g_tgt_obj:GetBoundingBox()
        tgt_label   = string.format("Vector  [%.3f, %.3f  to  %.3f, %.3f]",
                          tgt_bb.MinX, tgt_bb.MinY, tgt_bb.MaxX, tgt_bb.MaxY)
        ref_default_idx = 5  -- Material Center
    else
        -- Two vectors: reference = 1st, target = 2nd
        local ref_obj = vecs[1]
        g_tgt_obj     = vecs[2]
        -- Reference includes material snap points
        g_ref_snaps   = GetSnapPoints(ref_obj, mat_w, mat_h, true)
        -- Target does NOT include material snap points
        g_tgt_snaps   = GetSnapPoints(g_tgt_obj, mat_w, mat_h, false)
        local ref_bb  = ref_obj:GetBoundingBox()
        local tgt_bb  = g_tgt_obj:GetBoundingBox()
        ref_label     = string.format("Reference  [%.3f, %.3f  to  %.3f, %.3f]",
                            ref_bb.MinX, ref_bb.MinY, ref_bb.MaxX, ref_bb.MaxY)
        tgt_label     = string.format("Target  [%.3f, %.3f  to  %.3f, %.3f]",
                            tgt_bb.MinX, tgt_bb.MinY, tgt_bb.MaxX, tgt_bb.MaxY)
    end

    -- Store original target position for revert
    local orig_bb = g_tgt_obj:GetBoundingBox()
    g_orig_x = orig_bb.MinX
    g_orig_y = orig_bb.MinY

    local ref_default = g_ref_snaps[ref_default_idx] or g_ref_snaps[1]
    local tgt_default = g_tgt_snaps[tgt_default_idx] or g_tgt_snaps[1]
    local init_dx = tgt_default.x - ref_default.x
    local init_dy = tgt_default.y - ref_default.y

    local html_path = "file:" .. script_path .. "\\RelativeDistance.html"
    local dialog = HTML_Dialog(false, html_path, 460, 420, "Relative Distance")

    dialog:AddLabelField("RefLabel", ref_label)
    dialog:AddLabelField("TgtLabel", tgt_label)
    dialog:AddLabelField("StatusMsg", "Choose snap points, enter distances, click Apply.")

    dialog:AddDropDownList("RefSnap", ref_default.label)
    for _, p in ipairs(g_ref_snaps) do
        dialog:AddDropDownListValue("RefSnap", p.label)
    end

    dialog:AddDropDownList("TgtSnap", tgt_default.label)
    for _, p in ipairs(g_tgt_snaps) do
        dialog:AddDropDownListValue("TgtSnap", p.label)
    end

    dialog:AddTextField("DesiredDX", string.format("%.4f", init_dx))
    dialog:AddTextField("DesiredDY", string.format("%.4f", init_dy))

    dialog:ShowDialog()

    g_job     = nil
    g_tgt_obj = nil
    return true
end