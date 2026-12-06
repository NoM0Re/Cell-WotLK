local AddonName = ...
---@type Cell
local Cell = select(2, ...)

Cell.funcs = Cell.funcs or {}
---@class CellFuncs
local F = Cell.funcs

-- Lua API
local tinsert, tremove, format, max = table.insert, table.remove, string.format, math.max
local floor, ceil, abs = math.floor, math.ceil, math.abs

-- WoW API
local GetNumRaidMembers = _G.GetNumRaidMembers
local GetNumPartyMembers = _G.GetNumPartyMembers
local UnitClass = _G.UnitClass

-- supress stupid "partyX is not in your group" messages when zoning from blizzard secure handler
do
    local suppressUntil = 0
    local messages = {}
    for i = 1, 4 do
        messages[format(ERR_TARGET_NOT_IN_GROUP_S, "party"..i)] = true
    end

    local zoningFrame = CreateFrame("Frame")
    zoningFrame:RegisterEvent("PLAYER_LEAVING_WORLD")
    zoningFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
    zoningFrame:SetScript("OnEvent", function()
        suppressUntil = GetTime() + 10
    end)

    ChatFrame_AddMessageEventFilter("CHAT_MSG_SYSTEM", function(_, _, message)
        return GetTime() < suppressUntil and messages[message]
    end)
end

local CLASS_IDS = {
    WARRIOR = 1,
    PALADIN = 2,
    HUNTER = 3,
    ROGUE = 4,
    PRIEST = 5,
    DEATHKNIGHT = 6,
    SHAMAN = 7,
    MAGE = 8,
    WARLOCK = 9,
    DRUID = 11,
}

---@return boolean
function F.IsInRaid()
    return GetNumRaidMembers() > 0
end

---@return boolean
function F.IsInGroup()
    return GetNumPartyMembers() > 0 or GetNumRaidMembers() > 0
end

---@return integer
function F.GetNumGroupMembers()
    if F.IsInRaid() then
        return GetNumRaidMembers()
    end

    local numPartyMembers = GetNumPartyMembers()
    return numPartyMembers > 0 and numPartyMembers + 1 or 0
end

---@return string|nil classFile
---@return integer|nil classID
function F.UnitClassBase(unit)
    local _, classFile = UnitClass(unit)
    return classFile, CLASS_IDS[classFile]
end

local function SetDesaturated(texture, desaturated, ...)
    texture.isDesaturated = desaturated and 1 or 0
    return texture._SetDesaturated(texture, desaturated, ...)
end

local function SetTexture(texture, ...)
    local applied = texture._SetTexture(texture, ...)
    if texture.isDesaturated ~= nil then
        texture._SetDesaturated(texture, texture.isDesaturated == 1)
    end
    return applied
end

function F.FixTextureDesaturation(texture)
    if texture._SetDesaturated then return texture end

    texture._SetDesaturated = texture.SetDesaturated
    texture._SetTexture = texture.SetTexture
    texture.SetDesaturated = SetDesaturated
    texture.SetTexture = SetTexture
    return texture
end

-- Mortoize stability overlay 2026.12.05.1: validated, constant-time flipbook.
do
    local function positive(n)
        return type(n) == "number" and n == n and n > 0 and n < math.huge
    end
    local function integer(n) return positive(n) and n == floor(n) end
    local function valid(duration, rows, columns, frames)
        return positive(duration) and integer(rows) and integer(columns) and integer(frames)
            and frames <= rows * columns and positive(duration / frames)
    end
    local function SetFlipBookFrame(texture, frame, rows, columns)
        frame = frame - 1
        local row = floor(frame / columns)
        local column = frame - row * columns
        texture:SetTexCoord(column / columns, (column + 1) / columns, row / rows, (row + 1) / rows)
    end
    local function stop(updater)
        updater:SetScript("OnUpdate", nil)
        updater:Hide()
    end
    local function FlipBook_OnUpdate(self, elapsed)
        local d = self.data
        if not valid(d.duration, d.rows, d.columns, d.frames)
            or type(elapsed) ~= "number" or elapsed ~= elapsed or elapsed < 0 or elapsed == math.huge then
            stop(self); return
        end
        if d.looping then
            -- Reduce before addition; even huge finite deltas cannot overflow.
            local delta = elapsed % d.duration
            local remaining = d.duration - d.elapsed
            d.elapsed = delta >= remaining and delta - remaining or d.elapsed + delta
            d.currentFrame = math.min(d.frames, floor((d.elapsed / d.duration) * d.frames) + 1)
        elseif elapsed >= d.duration - d.elapsed then
            d.elapsed = d.duration
            d.currentFrame = d.frames
            stop(self)
        else
            d.elapsed = d.elapsed + elapsed
            d.currentFrame = math.min(d.frames, floor((d.elapsed / d.duration) * d.frames) + 1)
        end
        SetFlipBookFrame(d.texture, d.currentFrame, d.rows, d.columns)
    end
    local FlipBookPrototype = {}
    local function update(self, field, value)
        if value == nil then return true end
        local d = self.data
        local duration, rows, columns, frames = d.duration, d.rows, d.columns, d.frames
        if field == "duration" then duration = value
        elseif field == "rows" then rows = value
        elseif field == "columns" then columns = value
        else frames = value end
        if not valid(duration, rows, columns, frames) then return false, "invalid_flipbook_parameters" end
        d[field] = value
        d.frameDuration = duration / frames
        d.elapsed = d.elapsed % duration
        d.currentFrame = math.min(d.currentFrame, frames)
        SetFlipBookFrame(d.texture, d.currentFrame, rows, columns)
        return true
    end
    function FlipBookPrototype:Play()
        local d = self.data
        if not valid(d.duration, d.rows, d.columns, d.frames) then self:Stop(); return false end
        d.elapsed, d.currentFrame, d.frameDuration = 0, 1, d.duration / d.frames
        SetFlipBookFrame(d.texture, 1, d.rows, d.columns)
        self.updater:SetScript("OnUpdate", FlipBook_OnUpdate)
        self.updater:Show()
        return true
    end
    function FlipBookPrototype:Stop() stop(self.updater) end
    function FlipBookPrototype:SetDuration(value) return update(self, "duration", value) end
    function FlipBookPrototype:SetRows(value) return update(self, "rows", value) end
    function FlipBookPrototype:SetColumns(value) return update(self, "columns", value) end
    function FlipBookPrototype:SetFrames(value) return update(self, "frames", value) end
    function F.CreateFlipBook(texture, duration, rows, columns, frames, looping)
        duration, rows, columns, frames = duration or 1, rows or 1, columns or 1, frames or 1
        if not valid(duration, rows, columns, frames) then return nil, "invalid_flipbook_parameters" end
        local updater = CreateFrame("Frame", nil, texture:GetParent())
        updater:Hide()
        local data = {texture=texture, duration=duration, rows=rows, columns=columns, frames=frames,
            looping=looping ~= false, currentFrame=1, elapsed=0, frameDuration=duration / frames}
        updater.data = data
        SetFlipBookFrame(texture, 1, rows, columns)
        return setmetatable({updater=updater, data=data}, {__index=FlipBookPrototype})
    end
end

local function Clamp(value, min, max)
	if value > max then
		return max;
	elseif value < min then
		return min;
	end
	return value;
end

local PixelUtil = {}
F.PixelUtil = PixelUtil

local function PixelUtilRound(num)
    if num >= 0 then
        return floor(num + 0.5)
    else
        return ceil(num - 0.5)
    end
end

local pixelToUIUnitFactor
local pixelScaleFrame = CreateFrame("Frame")
pixelScaleFrame:RegisterEvent("DISPLAY_SIZE_CHANGED")
pixelScaleFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
pixelScaleFrame:SetScript("OnEvent", function()
    pixelToUIUnitFactor = nil
end)

function PixelUtil.GetPixelToUIUnitFactor()
    if not pixelToUIUnitFactor then
        -- Reuse the resolution-derived factor across size and position updates.
        local index = GetCurrentResolution()
        local resolution = index > 0 and select(index, GetScreenResolutions())
        local physicalHeight = resolution and tonumber((select(2, strsplit("x", resolution))))
        pixelToUIUnitFactor = physicalHeight and 768 / physicalHeight or 1
    end
    return pixelToUIUnitFactor
end

function PixelUtil.GetNearestPixelSize(uiUnitSize, layoutScale, minPixels)
    if uiUnitSize == 0 and (not minPixels or minPixels == 0) then
        return 0
    end

    layoutScale = layoutScale or UIParent:GetEffectiveScale()
    local uiUnitFactor = PixelUtil.GetPixelToUIUnitFactor()
    local numPixels = PixelUtilRound((uiUnitSize * layoutScale) / uiUnitFactor)

    if minPixels then
        if uiUnitSize < 0 then
            if numPixels > -minPixels then
                numPixels = -minPixels
            end
        elseif numPixels < minPixels then
            numPixels = minPixels
        end
    end

    return numPixels * uiUnitFactor / layoutScale
end

function PixelUtil.GetNearestPixelSizeForRegion(region, uiUnitSize, minPixels)
    return PixelUtil.GetNearestPixelSize(uiUnitSize, region:GetEffectiveScale(), minPixels)
end

function PixelUtil.SetPoint(region, point, relativeTo, relativePoint, x, y, minXPixels, minYPixels)
    region:SetPoint(point, relativeTo, relativePoint,
        PixelUtil.GetNearestPixelSizeForRegion(region, x or 0, minXPixels),
        PixelUtil.GetNearestPixelSizeForRegion(region, y or 0, minYPixels)
    )
end

function PixelUtil.SetWidth(region, width, minPixels)
    region:SetWidth(PixelUtil.GetNearestPixelSizeForRegion(region, width, minPixels))
end

function PixelUtil.SetHeight(region, height, minPixels)
    region:SetHeight(PixelUtil.GetNearestPixelSizeForRegion(region, height, minPixels))
end

function PixelUtil.SetSize(region, width, height, minWidthPixels, minHeightPixels)
    PixelUtil.SetWidth(region, width, minWidthPixels)
    PixelUtil.SetHeight(region, height, minHeightPixels)
end

---@return nil
function F.noop() end

---@return nil
function F.AlphaSetFromTo(alphaAnim, fromAlpha, toAlpha)
    fromAlpha = Clamp(fromAlpha or 0, 0, 1)
    toAlpha   = Clamp(toAlpha   or 0, 0, 1)

    alphaAnim:SetChange(toAlpha - fromAlpha)
end

UNIT_NAME_FONT_KOREAN = "Interface\\Addons\\Cell\\Media\\Fonts\\2002B.TTF"
UNIT_NAME_FONT_CHINESE = "Interface\\Addons\\Cell\\Media\\Fonts\\ARKai_T.ttf"
UNIT_NAME_FONT_CYRILLIC = "Interface\\Addons\\Cell\\Media\\Fonts\\FRIZQT___CYR.TTF"
UNIT_NAME_FONT_ROMAN = "Interface\\Addons\\Cell\\Media\\Fonts\\FRIZQT__.TTF"

---@return nil
function F.SetEnabled(frame, enabled)
	if frame:IsObjectType("EditBox") then
		frame:EnableMouse(enabled)
		if not enabled then frame:ClearFocus() end
		local onChanged = frame:GetScript(enabled and "OnEnable" or "OnDisable")
		if onChanged then onChanged(frame) end
	elseif frame.SetEnabled then
		-- Cell widgets provide their own SetEnabled method.
		frame:SetEnabled(enabled)
	elseif frame.Enable and frame.Disable then
		if enabled then
			frame:Enable()
		else
			frame:Disable()
		end
	end
end

---@return nil
function F.SetShown(frame, shown)
    if shown then
        frame:Show()
    else
        frame:Hide()
    end
end

do
    local DBMEncounterIDRevision = 20250929200404
    local encounterInProgress = false
    local dbmRegistered
    local tracker = CreateFrame("Frame")
    local DBMEncounterEvents = {
        DBM_Pull = {"EncounterStart"},
        DBM_Kill = {"EncounterEnd", 1},
        DBM_Wipe = {"EncounterEnd", 0},
    }
    local GetDBMEncounterID = function()
        return 0
    end

    function F.IsEncounterInProgress()
        return encounterInProgress
    end

    local function OnDBMEncounterEvent(event, mod)
        local eventName, success = unpack(DBMEncounterEvents[event])
        local currentEncounterID = GetDBMEncounterID(mod)
        local currentEncounterName = mod.combatInfo.name or ""
        local _, _, currentDifficultyID, _, currentGroupSize = GetInstanceInfo()

        encounterInProgress = event == "DBM_Pull"
        Cell.Fire(eventName, currentEncounterID, currentEncounterName, currentDifficultyID or 0, currentGroupSize or 0, success)
    end

    local function RegisterDBMEncounterCallbacks()
        if dbmRegistered then
            return
        end

        local loadedDBM = DBM
        if type(loadedDBM) ~= "table" or type(loadedDBM.RegisterCallback) ~= "function" or type(loadedDBM.Revision) ~= "number" then
            return
        end

        local dbmHasEncounterIDs = loadedDBM.Revision >= DBMEncounterIDRevision
        if dbmHasEncounterIDs then
            GetDBMEncounterID = function(mod)
                return tonumber(mod.encounterId) or 0
            end
        end
        for event in pairs(DBMEncounterEvents) do
            loadedDBM:RegisterCallback(event, OnDBMEncounterEvent)
        end

        dbmRegistered = true
        tracker:UnregisterEvent("ADDON_LOADED")
    end

    tracker:RegisterEvent("ADDON_LOADED")
    tracker:SetScript("OnEvent", function(_, _, addonName)
        if addonName == "DBM-Core" then
            RegisterDBMEncounterCallbacks()
        end
    end)

    RegisterDBMEncounterCallbacks()
end

---@return table
function F.Mixin(object, ...)
	for i = 1, select("#", ...) do
		local mixin = select(i, ...);
		for k, v in pairs(mixin) do
			object[k] = v;
		end
	end
	return object;
end

function F.CreateFromMixins(...)
	return F.Mixin({}, ...)
end

function F.FixStatusBar(statusBar)
    local setValue, getValue = statusBar.SetValue, statusBar.GetValue
    local setMinMaxValues = statusBar.SetMinMaxValues
    local setStatusBarColor = statusBar.SetStatusBarColor
    local lastValue
    local lastR, lastG, lastB, lastA
    local empty = false

    function statusBar:SetValue(value)
        local minValue, maxValue = self:GetMinMaxValues()
        empty = minValue == 0 and value <= 0
        if empty and maxValue > 0 then
            value = math.min(0.0001, maxValue * 0.0001)
        end
        if lastValue ~= value then
            setValue(self, value)
            lastValue = value
        end
    end

    function statusBar:GetValue()
        if empty and self:GetMinMaxValues() == 0 then return 0 end
        return getValue(self)
    end

    function statusBar:SetMinMaxValues(minValue, maxValue)
        local currentMin, currentMax = self:GetMinMaxValues()
        if currentMin ~= minValue or currentMax ~= maxValue then
            setMinMaxValues(self, minValue, maxValue)
            lastValue = nil
        end
    end

    function statusBar:SetStatusBarColor(r, g, b, a)
        a = a or 1
        if lastR ~= r or lastG ~= g or lastB ~= b or lastA ~= a then
            setStatusBarColor(self, r, g, b, a)
            lastR, lastG, lastB, lastA = r, g, b, a
        end
    end
end

function F.SetStatusBarRotatesTexture(statusBar, rotate)
    statusBar.rotatesTexture = rotate and true or false

    local texture = statusBar:GetStatusBarTexture()
    if statusBar.rotatesTexture and statusBar:GetOrientation() == "VERTICAL" then
        texture:SetTexCoord(0, 1, 1, 1, 0, 0, 1, 0)
    else
        texture:SetTexCoord(0, 0, 0, 1, 1, 0, 1, 1)
    end
end

do
    local driver = CreateFrame("Frame")
    local activeBars = {}
    local barsActive

    local function FrameDeltaLerp(startValue, endValue, amount, elapsed)
        if startValue == endValue then
            return endValue
        end

        amount = 1 - (1 - amount) ^ (elapsed * 60)
        return startValue + (endValue - startValue) * amount
    end

    local function IsCloseEnough(bar, newValue, targetValue)
        local min, max = bar:GetMinMaxValues()
        local range = max - min
        if range > 0 then
            return abs((newValue - targetValue) / range) < 0.00001
        end

        return true
    end

    local function ProcessSmoothStatusBars(self, elapsed)
        barsActive = 0

        for bar, targetValue in pairs(activeBars) do
            local effectiveTargetValue = Clamp(targetValue, bar:GetMinMaxValues())
            local newValue = FrameDeltaLerp(bar:GetValue(), effectiveTargetValue, 0.25, elapsed)

            if IsCloseEnough(bar, newValue, effectiveTargetValue) then
                activeBars[bar] = nil
                bar:SetValue(effectiveTargetValue)
            else
                bar:SetValue(newValue)
            end

            barsActive = barsActive + 1
        end

        if barsActive == 0 then
            self:SetScript("OnUpdate", nil)
            barsActive = nil
        end
    end

    F.SmoothStatusBarMixin = {}

    function F.SmoothStatusBarMixin:ResetSmoothedValue(value)
        local targetValue = activeBars[self]
        if targetValue then
            activeBars[self] = nil
            self:SetValue(value or targetValue)
        elseif value then
            self:SetValue(value)
        end
    end

    function F.SmoothStatusBarMixin:SetSmoothedValue(value)
        if self:GetValue() == Clamp(value, self:GetMinMaxValues()) then
            activeBars[self] = nil
            -- Apply the Wrath zero-value workaround even on a newly created empty bar.
            self:SetValue(value)
            return
        end

        if activeBars[self] == value then return end
        activeBars[self] = value

        if not barsActive then
            driver:SetScript("OnUpdate", ProcessSmoothStatusBars)
        end
    end

    function F.SmoothStatusBarMixin:SetMinMaxSmoothedValue(min, max)
        self:SetMinMaxValues(min, max)

        local targetValue = activeBars[self]
        if targetValue then
            local ratio = 1
            if max ~= 0 and self.lastSmoothedMax and self.lastSmoothedMax ~= 0 then
                ratio = max / self.lastSmoothedMax
            end

            activeBars[self] = targetValue * ratio
        end

        self.lastSmoothedMin = min
        self.lastSmoothedMax = max
    end
end

-- C_Timer
do
	local C_FunctionContainers, C_Timer, RunNextFrame
	local containerStates = setmetatable({}, { __mode = "k" })
	local ContainerMethods = {}
	local ContainerMetatable

	local function GetContainerState(container)
		return containerStates[container]
	end

	local function CreateContainerView(state)
		local container = setmetatable({}, ContainerMetatable)
		containerStates[container] = state
		return container
	end

	ContainerMetatable = {
		__index = function(container, key)
			local method = ContainerMethods[key]
			if method then
				return method
			end
			return GetContainerState(container).fields[key]
		end,
		__newindex = function(container, key, value)
			if ContainerMethods[key] then
				error("Attempted to assign to read-only key '" .. key .. "'", 2)
			end
			GetContainerState(container).fields[key] = value
		end,
		__eq = function(left, right)
			return GetContainerState(left) == GetContainerState(right)
		end,
		__metatable = true,
	}

	C_FunctionContainers = {}

	function C_FunctionContainers.CreateCallback(callback)
		if type(callback) ~= "function" then
			error(("Bad argument #1 to 'CreateCallback' (function expected, got %s)"):format(callback ~= nil and type(callback) or "no value"), 2)
		end

		return CreateContainerView({
			callback = callback,
			cancelled = false,
			fields = {},
		})
	end

	function ContainerMethods:Cancel()
		GetContainerState(self).cancelled = true
	end

	function ContainerMethods:IsCancelled()
		return GetContainerState(self).cancelled
	end

	function ContainerMethods:Invoke(...)
		local state = GetContainerState(self)
		if not state.cancelled then
			state.callback(...)
		end
	end

	C_Timer = {}
	local waitTable = {}

	local function ReleaseTicker(ticker)
		ticker.state = nil
		ticker.callbackView = nil
	end

	local total = 0

	local function WaitFunc(self)
		local now = GetTime()
		local i = 1

		while i <= total do
			local ticker = waitTable[i]
			local elapsed = floor((now - ticker.lastUpdate) * 1000 + 0.5) % 2^32

			if ticker.state.cancelled then
				ReleaseTicker(table.remove(waitTable, i))
				total = total - 1
			elseif ticker.delay > elapsed then
				ticker.delay = ticker.delay - elapsed
				ticker.lastUpdate = now
				i = i + 1
			else
				if ticker.iterations ~= 1 then
					ticker.lastUpdate = GetTime()
				end
				local ok, err = pcall(ticker.state.callback, ticker.callbackView)
				if not ok then
					pcall(geterrorhandler(), err)
				end

				if ticker.state.cancelled then
					ReleaseTicker(table.remove(waitTable, i))
					total = total - 1
				elseif ticker.iterations == -1 then
					ticker.delay = ticker.duration
					i = i + 1
				elseif ticker.iterations > 1 then
					ticker.iterations = ticker.iterations - 1
					ticker.delay = ticker.duration
					i = i + 1
				elseif ticker.iterations == 1 then
					ReleaseTicker(table.remove(waitTable, i))
					total = total - 1
				end
			end
		end

		total = #waitTable
		if total == 0 then
			self:Hide()
		end
	end

	local waitFrame = CreateFrame("Frame")
	waitFrame:Hide()
	waitFrame:SetScript("OnUpdate", WaitFunc)

	local function AddDelayedCall(ticker)
		local delay = floor(ticker.delay * 1000)
		if delay * 0.001 < ticker.delay then
			delay = delay + 1
		end
		ticker.delay = delay
		ticker.duration = delay
		ticker.lastUpdate = GetTime()
		table.insert(waitTable, ticker)
		waitFrame:Show()
	end

	local function ValidateArguments(duration, callback, callFunc)
		if type(duration) ~= "number" then
			error(("Bad argument #1 to '%s' (number expected, got %s)"):format(callFunc, duration ~= nil and type(duration) or "no value"), 2)
		elseif type(callback) ~= "function" and not GetContainerState(callback) then
			error(("Bad argument #2 to '%s' (function expected, got %s)"):format(callFunc, callback ~= nil and type(callback) or "no value"), 2)
		end
	end

	local function ValidateIterations(iterations)
		if iterations ~= nil and (type(iterations) ~= "number" or iterations < 1 or iterations ~= floor(iterations)) then
			error(("Bad argument #3 to 'NewTicker' (positive integer expected, got %s)"):format(iterations ~= nil and tostring(iterations) or "no value"), 3)
		end
	end

	function C_Timer.After(duration, callback)
		ValidateArguments(duration, callback, "After")

		local state = GetContainerState(callback) or {
			callback = callback,
			cancelled = false,
			fields = {},
		}
		AddDelayedCall({
			state = state,
			callbackView = CreateContainerView(state),
			iterations = 1,
			delay = math.max(0.01, duration),
		})
	end

	local function CreateTicker(duration, callback, iterations)
		local state = GetContainerState(callback) or {
			callback = callback,
			cancelled = false,
			fields = {},
		}
		local ticker = {
			state = state,
			callbackView = CreateContainerView(state),
			iterations = iterations or -1,
			delay = math.max(0.01, duration),
		}

		AddDelayedCall(ticker)
		return CreateContainerView(state)
	end

	function C_Timer.NewTicker(duration, callback, iterations)
		ValidateArguments(duration, callback, "NewTicker")
		ValidateIterations(iterations)
		return CreateTicker(duration, callback, iterations)
	end

	function C_Timer.NewTimer(duration, callback)
		ValidateArguments(duration, callback, "NewTimer")
		return CreateTicker(duration, callback, 1)
	end

	function C_Timer.CancelTimer(ticker, silent)
		if ticker and ticker.Cancel then
			ticker:Cancel()
		elseif not silent then
			error(AddonName .. ": CancelTimer(timer[, silent]): '" .. tostring(ticker) .. "' - no such timer registered")
		end
		return nil
	end

	function RunNextFrame(callback)
		C_Timer.After(0, callback)
	end
	-- Keep Cell's implementation internal and only provide globals that are absent.
	local exports = {
		C_FunctionContainers = C_FunctionContainers,
		C_Timer = C_Timer,
		RunNextFrame = RunNextFrame,
	}
	for name, value in pairs(exports) do
		F[name] = value
		if not _G[name] then
			_G[name] = value
		end
	end
end
