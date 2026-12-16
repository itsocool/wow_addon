local noop = function() end
local methods = {
    SetFrameStrata = noop, SetClampedToScreen = noop, SetMovable = noop,
    EnableMouse = noop, RegisterForDrag = noop, StartMoving = noop, StopMovingOrSizing = noop,
    SetWidth = noop, SetAutoFocus = noop, SetNumeric = noop, SetMaxLetters = noop,
    SetJustifyH = function(self, alignment) self.justifyH = alignment end,
    SetAllPoints = noop, SetHighlightTexture = noop, SetWordWrap = noop, SetMaxLines = noop,
    SetHitRectInsets = noop, SetTexture = noop, SetColorTexture = noop,
    SetTexCoord = noop, SetTextColor = noop, EnableMouseWheel = noop, SetHeight = noop,
}
function methods:SetSize(width, height) self.width, self.height = width, height end
function methods:SetPoint(_, x, y) self.x, self.y = x, y end
function methods:SetText(value) self.text = value end
function methods:GetText() return self.text or "" end
function methods:SetNumber(value) self.text = tostring(value) end
function methods:GetNumber() return tonumber(self.text) or 0 end
function methods:SetScript(event, handler) self.scripts[event] = handler end
function methods:RegisterEvent(event) self.registered[event] = true end
function methods:UnregisterEvent(event) self.registered[event] = nil end
function methods:SetEnabled(enabled) self.enabled = enabled end
function methods:IsEnabled() return self.enabled ~= false end
function methods:RegisterForClicks(direction) self.clickDirection = direction end
function methods:SetAttribute(name, value)
    self.attributes = self.attributes or {}
    self.attributes[name] = value
end
function methods:SetChecked(checked) self.checked = checked end
function methods:GetChecked() return self.checked end
function methods:IsShown() return self.shown end
function methods:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
function methods:SetParent(parent) self.parent = parent end
function methods:GetParent() return self.parent end
local focused
function GetCurrentKeyBoardFocus() return focused end
function methods:SetFocus() focused = self end
function methods:HasFocus() return focused == self end
function methods:ClearFocus() if focused == self then focused = nil end end
function methods:IsObjectType(kind) return self.kind == kind end
function methods:SetShown(shown)
    local previouslyShown = self.shown
    self.shown = shown
    if previouslyShown and not shown and self.scripts.OnHide then self.scripts.OnHide(self) end
    if not previouslyShown and shown and self.scripts.OnShow then self.scripts.OnShow(self) end
end
function methods:Show() self:SetShown(true) end
function methods:Hide() self:SetShown(false) end

local frames = {}
local function makeFrame(kind)
    local frame = setmetatable({ kind = kind, shown = true, scripts = {}, registered = {} }, { __index = methods })
    frames[#frames + 1] = frame
    return frame
end
function methods:CreateFontString() return CreateFrame("FontString", nil, self) end
function methods:CreateTexture() return CreateFrame("Texture", nil, self) end
function CreateFrame(kind, name, parent)
    local frame = makeFrame(kind)
    frame:SetParent(parent)
    if name then _G[name] = frame end
    if name == "ForeverBidWatchPanel" then frame.TitleText = makeFrame("FontString") end
    return frame
end

function CreateDataProvider(rows)
    return { collection = rows or {} }
end

function CreateScrollBoxListLinearView()
    return {
        SetElementExtent = function(self, extent) self.extent = extent end,
        SetElementInitializer = function(self, _, initializer) self.initialize = initializer end,
    }
end

ScrollBoxConstants = { NoScrollInterpolation = true, RetainScrollPosition = true }
ScrollUtil = {
    InitScrollBoxListWithScrollBar = function(box, _, view)
        local frames, data, first = {}, {}, 1
        local function update()
            local count = math.floor(box.height / view.extent)
            first = math.max(1, math.min(first, #data - count + 1))
            for index = 1, count do
                local dataIndex = first + index - 1
                if data[dataIndex] then
                    local row = frames[index] or CreateFrame("Button", nil, box)
                    frames[index] = row
                    row.GetOrderIndex = function() return dataIndex end
                    view.initialize(row, data[dataIndex])
                    row:Show()
                elseif frames[index] then
                    frames[index]:Hide()
                end
            end
        end
        function box:SetDataProvider(provider, retain)
            data = provider.collection
            if not retain then first = 1 end
            update()
        end
        function box:ForEachFrame(fn)
            for _, row in ipairs(frames) do
                if row:IsShown() then fn(row, data[row:GetOrderIndex()]) end
            end
        end
        function box:GetDataProviderSize() return #data end
        function box:ScrollToElementDataIndex(index) first = index; update() end
        function box:ScrollToBegin() first = 1; update() end
        function box:ScrollToEnd() first = #data; update() end
    end,
}

local now, timers, calls, callArgs = 0, {}, {}, {}
local userInput
local inCombat, spaceBinding, combatDriver
function InCombatLockdown() return inCombat end
function SetOverrideBindingClick(owner, _, key, name, mouseButton)
    assert(not inCombat and key == "SPACE" and _G[name])
    spaceBinding = { owner = owner, button = _G[name], mouseButton = mouseButton }
end
local function clearBindings(owner)
    if spaceBinding and spaceBinding.owner == owner then spaceBinding = nil end
end
function ClearOverrideBindings(owner)
    assert(not inCombat)
    clearBindings(owner)
end
function RegisterStateDriver(owner, state, condition)
    assert(condition == "[combat] combat; nocombat")
    local snippet = owner.attributes["_onstate-" .. state]
    local handler = assert(loadstring("return function(self, newstate) " .. snippet .. " end"))()
    combatDriver = function(value)
        handler({ ClearBindings = function() clearBindings(owner) end }, value)
    end
end
local function pressSpace(direction)
    if not spaceBinding then return end
    local button = spaceBinding.button
    if not button:IsVisible() or button.clickDirection ~= direction then return end
    userInput = true
    button.scripts.OnClick(button, spaceBinding.mouseButton)
    userInput = nil
end
C_Timer = {}
function C_Timer.After(delay, callback)
    timers[#timers + 1] = { at = now + delay, callback = callback }
end
local function advance(delay)
    local deadline = now + delay
    while true do
        table.sort(timers, function(a, b) return a.at < b.at end)
        if not timers[1] or timers[1].at > deadline then break end
        local timer = table.remove(timers, 1)
        now = timer.at
        timer.callback()
    end
    now = deadline
end
function GetMoney() return 100000 end
function GetTime() return now end
function date(format) return os.date(format, 1700000000 + math.floor(now)) end
function PlaySoundFile() end
C_CurrencyInfo = {
    GetCoinTextureString = function(copper)
        return string.format("|Ttest-coins-%d:12|t", copper)
    end,
}
function hooksecurefunc(owner, name, hook)
    local fn = owner[name]
    owner[name] = function(...)
        local result = fn(...)
        hook(...)
        return result
    end
end

local key = { itemID = 2770, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
local nameIsLoaded = true
C_Item = {
    GetItemNameByID = function(id)
        if id == 2770 then return nameIsLoaded and "Copper Ore" or nil end
        return "Item " .. id
    end,
    GetItemInfoInstant = function(id) return tonumber(id) end,
    GetItemIconByID = function() return 134400 end,
    RequestLoadItemDataByID = noop,
}
local commodityResults = { { unitPrice = 20, quantity = 5, owners = { "CopperSmith" }, totalNumberOfOwners = 1 } }
C_AuctionHouse = {
    GetBrowseResults = function() return { { itemKey = key } } end,
    GetNumCommoditySearchResults = function() return #commodityResults end,
    GetCommoditySearchResultInfo = function(_, index) return commodityResults[index] end,
    HasFullBrowseResults = function() return true end,
    HasFullCommoditySearchResults = function() return true end,
    GetQuoteDurationRemaining = function() return 4 end,
    IsThrottledMessageSystemReady = function() return true end,
    FavoritesAreAvailable = function() return true end,
    HasFavorites = function() return true end,
    IsFavoriteItem = function(itemKey) return itemKey.itemID == key.itemID end,
}
for _, method in ipairs({
    "SendBrowseQuery", "SendSearchQuery", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "CancelCommoditiesPurchase",
    "SearchForFavorites", "PlaceBid",
}) do
    C_AuctionHouse[method] = function(...)
        if method == "StartCommoditiesPurchase" or method == "PlaceBid" then
            assert(userInput, method .. " requires user input")
        end
        calls[method] = (calls[method] or 0) + 1
        callArgs[method] = { ... }
    end
end
local luaPcall = pcall
function pcall(fn, ...)
    if fn == C_AuctionHouse.StartCommoditiesPurchase or fn == C_AuctionHouse.PlaceBid then
        -- The client can discard a hardware-restricted call made through pcall.
        return true
    end
    return luaPcall(fn, ...)
end
ChatFrameUtil = { InsertLink = noop }
StackSplitFrame = CreateFrame("Frame")
StackSplitFrame:Hide()
local menu
MenuUtil = {
    CreateContextMenu = function(owner, initializer)
        menu = {}
        initializer(owner, {
            CreateButton = function(_, label, action) menu[label] = action end,
        })
    end,
}
Enum = { AuctionHouseSortOrder = { Price = 2 }, PlayerInteractionType = { Auctioneer = 1 } }
SlashCmdList = {}
ForeverBidWatchDB = { watches = {} }

AuctionHouseFrameDisplayMode = { Buy = { "BuyFrame" }, Auctions = { "AuctionsFrame" } }
local function loadAuctionHouse()
    AuctionHouseFrame = CreateFrame("Frame", "AuctionHouseFrame")
    AuctionHouseFrame.BuyFrame = CreateFrame("Frame", nil, AuctionHouseFrame)
    AuctionHouseFrame.AuctionsFrame = CreateFrame("Frame", nil, AuctionHouseFrame)
    AuctionHouseFrame.Tabs = { CreateFrame("Button", nil, AuctionHouseFrame) }
    function AuctionHouseFrame:SetDisplayMode(mode)
        self.displayMode = mode
        self.BuyFrame:SetShown(mode == AuctionHouseFrameDisplayMode.Buy)
        self.AuctionsFrame:SetShown(mode == AuctionHouseFrameDisplayMode.Auctions)
    end
    AuctionHouseFrame.SetTitle = methods.SetText
    AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
end
PanelTemplates_TabResize = noop
function PanelTemplates_SelectTab(tab) tab.selected = true end
function PanelTemplates_DeselectTab(tab) tab.selected = false end
WOW_PROJECT_ID, WOW_PROJECT_CAMELOT = 10, 10
strmatch = string.match

local toc = assert(io.open("ForeverBidWatch/ForeverBidWatch.toc"))
local version = assert(toc:read("*a"):match("## Version: ([%d.]+)"))
toc:close()
local addonTabLabel = "즉시구매"
C_AddOns = {
    GetAddOnMetadata = function(name, field)
        assert(name == "ForeverBidWatch")
        if field == "Version" then return version end
        assert(field == "Category")
        return "경매"
    end,
}
AddonList = { ScrollBox = { SetDataProvider = noop } }
local function checkAddonCategorySort()
    local function node(data)
        return { GetData = function() return data end }
    end
    local function stockSort(a, b)
        a, b = a:GetData(), b:GetData()
        if a.category and b.category then return a.category < b.category end
        if a.addonIndex and b.addonIndex then return a.addonIndex < b.addonIndex end
        return a.category ~= nil
    end
    local auction = node({ category = "경매" })
    local combat = node({ category = "Combat" })
    local inventory = node({ category = "Inventory" })
    local standalone = node({ addonIndex = 1 })
    local nodes = { combat, inventory, auction, standalone }
    local root = { sortComparator = stockSort }
    local provider = {
        GetRootNode = function() return root end,
        SetSortComparator = function(_, comparator) table.sort(nodes, comparator) end,
        Invalidate = function(self) self.invalidated = true end,
    }
    AddonList.ScrollBox:SetDataProvider(provider)
    assert(provider.invalidated and nodes[1] == auction and nodes[2] == combat
        and nodes[3] == inventory and nodes[4] == standalone)
end

local addon = {}
for line in io.lines("ForeverBidWatch/ForeverBidWatch.toc") do
    local script = line:match("^([^#].*%.lua)%s*$")
    if script then assert(loadfile("ForeverBidWatch/" .. script:gsub("\\", "/")))("ForeverBidWatch", addon) end
end
local function fire(event, ...)
    for _, frame in ipairs(frames) do
        if frame.registered[event] then frame.scripts.OnEvent(frame, event, ...) end
    end
end
local function findButton(label)
    for _, frame in ipairs(frames) do
        if frame.kind == "Button" and frame.text == label and frame:IsVisible() then return frame end
    end
end
local function click(label)
    local frame = assert(findButton(label), "Missing visible button " .. label)
    assert(frame.enabled ~= false, "Disabled button " .. label)
    userInput = true
    frame.scripts.OnClick(frame)
    userInput = nil
end
local function visibleText(label, pane)
    for _, frame in ipairs(frames) do
        if frame.kind == "FontString" and frame.text == label and frame:IsVisible()
            and (not pane or frame:GetParent() == pane or frame:GetParent():GetParent() == pane) then return frame end
    end
end
local function visibleRows(pane)
    local rows = {}
    for _, frame in ipairs(frames) do
        if frame.data and frame:IsVisible() and frame:GetParent():GetParent() == pane then
            rows[#rows + 1] = frame
        end
    end
    return rows
end

local legacyCondition = { id = 2770, cap = 100, quantity = 3, keepWatching = true }
ForeverBidWatchDB = { watches = { legacyCondition }, lastSelectedItemID = 2770 }
fire("ADDON_LOADED", "ForeverBidWatch")
assert(ForeverBidWatchDB.watches[1] == legacyCondition and ForeverBidWatchDB.lastSelectedItemID == 2770)
assert(legacyCondition.id == 2770 and legacyCondition.cap == 100 and not legacyCondition.quantity and not legacyCondition.keepWatching)
ForeverBidWatchDB.watches, ForeverBidWatchDB.lastSelectedItemID = {}, nil
fire("PLAYER_LOGIN")
checkAddonCategorySort()
fire("AUCTION_HOUSE_SHOW")
assert(not ForeverBidWatchDB.debugEnabled and ForeverBidWatchDB.debugLog.sequence == 0)
local function debugCommand(action)
    local output, original = {}, print
    print = function(line) output[#output + 1] = line end
    SlashCmdList.FOREVERBIDWATCH("debug " .. action)
    print = original
    return output
end
debugCommand("on")
assert(ForeverBidWatchDB.debugEnabled)
loadAuctionHouse()
fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", Enum.PlayerInteractionType.Auctioneer)
local panel = ForeverBidWatchPanel
assert(panel:GetParent() == AuctionHouseFrame and not panel:IsShown())
assert(AuctionHouseFrame.BuyFrame:IsShown())
assert(not spaceBinding)
click(addonTabLabel)
assert(panel:IsShown() and not AuctionHouseFrame.BuyFrame:IsShown())
assert(not findButton("즉시 구매"):IsEnabled() and not spaceBinding, "The inactive button must leave Space unbound")
assert(AuctionHouseFrame:GetText() == "포에버 경매장 구매 도우미")
assert(visibleText("v" .. version):GetParent() == panel)
local conditions = assert(visibleText("구매 조건")):GetParent()
local search = assert(visibleText("검색 결과")):GetParent()
local history = assert(visibleText("구매 결과")):GetParent()
assert(not visibleText("구매 수량", conditions) and not visibleText("목표 반복", conditions))
for _, label in ipairs({ "아이템", "판매자", "가격", "수량", "상태" }) do
    assert(visibleText(label, history).justifyH == "LEFT", label)
end
assert(visibleText("가격", search).justifyH == "RIGHT")
assert(conditions.x < search.x and search.x == history.x and search.y > history.y)
assert(search.height == 151 and history.height == 281)
assert(search.y - search.height - history.y == 8 and history.y - history.height == conditions.y - conditions.height)
assert(not findButton("새로고침"), "검색 결과의 새로고침 버튼이 제거되어야 합니다.")
local stopLabel = "구매 감시 중지"
for _, action in ipairs({ "구매 감시 시작", stopLabel, "즉시 구매" }) do
    assert(findButton(action):GetParent() == search)
end
AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.Auctions)
assert(not panel:IsShown() and AuctionHouseFrame.AuctionsFrame:IsShown())
SlashCmdList.FOREVERBIDWATCH()
assert(panel:IsShown() and not AuctionHouseFrame.AuctionsFrame:IsShown())
SlashCmdList.FOREVERBIDWATCH()
assert(not panel:IsShown() and AuctionHouseFrame.BuyFrame:IsShown())
click(addonTabLabel)
advance(1)
assert(not calls.SendBrowseQuery)
assert(findButton("구매 감시 시작").enabled == false and findButton("즉시 구매").enabled == false)
assert(findButton(stopLabel).enabled == false)
local inputs = {}
for _, frame in ipairs(frames) do
    if frame.kind == "EditBox" then inputs[#inputs + 1] = frame end
end
assert(#inputs == 6)
local intervalInput, purchaseQuantity = inputs[5], inputs[6]
assert(intervalInput:GetNumber() == 650)
local link = "|cff1eff00|Hitem:2770:0:0|h[Copper Ore]|h|r"
ChatFrameUtil.InsertLink(link)
assert(inputs[1]:GetText() == "")
inputs[1]:SetFocus()
ChatFrameUtil.InsertLink(link)
assert(inputs[1]:GetText() == "Copper Ore")
StackSplitFrame:Show()
advance(0)
assert(not StackSplitFrame:IsShown())
click("저장")
assert(#ForeverBidWatchDB.watches == 0)
inputs[3]:SetNumber(1)
intervalInput:SetNumber(0)
click("저장")
assert(#ForeverBidWatchDB.watches == 0)
intervalInput:SetNumber(650)
click("저장")
assert(#ForeverBidWatchDB.watches == 1 and ForeverBidWatchDB.watches[1].cap == 100
    and ForeverBidWatchDB.lastSelectedItemID == 2770)
assert(visibleText("Copper Ore"))
assert(visibleRows(conditions)[1].amount:GetText() == "|Ttest-coins-100:12|t", "상한가에 화폐 아이콘을 표시해야 합니다.")

fire("AUCTION_HOUSE_CLOSED")
AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
fire("AUCTION_HOUSE_SHOW")
fire("AUCTION_HOUSE_SHOW")
advance(1)
assert(not calls.SendBrowseQuery)
assert(not panel:IsShown())
local tabLibrary = LibStub("LibAHTab-1-0")
local otherPanel = CreateFrame("Frame", nil, AuctionHouseFrame)
tabLibrary:CreateTab("OtherAuctionAddon", otherPanel, "Other")
click("Other")
click(addonTabLabel)
assert(panel:IsShown() and not otherPanel:IsShown())
assert(inputs[1]:GetText() == "Copper Ore" and inputs[3]:GetNumber() == 1)

click("즐겨찾기")
advance(1)
assert(calls.SearchForFavorites == 1 and not calls.SendBrowseQuery)
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
assert(menu and menu["Copper Ore"])
inputs[1]:SetText("")
menu["Copper Ore"]()
assert(inputs[1]:GetText() == "Copper Ore")

local originalCommodityResults = commodityResults
commodityResults = {
    { unitPrice = 50, quantity = 1, containsAccountItem = true },
    { unitPrice = 20, quantity = 4, containsOwnerItem = true, numOwnerItems = 1,
        owners = { "player", "Miner" }, totalNumberOfOwners = 3 },
    { unitPrice = 20, quantity = 2, owners = { "CopperSmith" }, totalNumberOfOwners = 1 },
    { unitPrice = 90, quantity = 2 },
    { unitPrice = 101, quantity = 1 },
    { unitPrice = 30, quantity = 8 },
    { unitPrice = 35, quantity = 1 },
    { unitPrice = 60, quantity = 1 },
    { unitPrice = 70, quantity = 1 },
}
click("구매 감시 시작")
assert(findButton(stopLabel).enabled)
assert(not spaceBinding, "Space must remain unbound while waiting for results")
advance(1)
assert(calls.SendBrowseQuery == 1 and callArgs.SendBrowseQuery[1].searchString == "Copper Ore")
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
advance(1)
assert(calls.SendSearchQuery == 1 and callArgs.SendSearchQuery[3] == false, "Use the default Buy tab's grouping")
fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2770)
assert(findButton("즉시 구매"):IsEnabled() and spaceBinding, "A buyable result must bind Space")
inCombat = true
combatDriver("combat")
assert(not spaceBinding)
inCombat = false
fire("PLAYER_REGEN_ENABLED")
assert(spaceBinding, "The enabled button must regain Space after combat")
local watchedRows = visibleRows(search)
local results = assert(watchedRows[1]:GetParent().GetDataProviderSize and watchedRows[1]:GetParent(), "Search must use one scrollable list")
assert(visibleText("가격") and results:GetDataProviderSize() == 8 and #watchedRows == 2)
for _, frame in ipairs(frames) do
    assert(frame:GetParent() ~= search or (frame.text ~= "‹" and frame.text ~= "›"))
end
assert(watchedRows[1].amount:GetText() == "|Ttest-coins-20:12|t" and watchedRows[1].count:GetText() == "2")
assert(watchedRows[2].amount:GetText() == "|Ttest-coins-20:12|t" and watchedRows[2].count:GetText() == "4")
assert(not visibleText("판매자", search) and visibleText("판매자", history))
assert(not watchedRows[1].seller and not watchedRows[1].data.seller)
results:ScrollToElementDataIndex(3)
assert(watchedRows[1].amount:GetText() == "|Ttest-coins-30:12|t" and watchedRows[1].count:GetText() == "8")
results:ScrollToElementDataIndex(5)
assert(not watchedRows[1].enabled)
results:ScrollToEnd()
local lastRow = visibleRows(search)[2]
assert(lastRow.amount:GetText() == "|Ttest-coins-90:12|t" and lastRow.count:GetText() == "2")
lastRow.scripts.OnDoubleClick(lastRow, "LeftButton")
assert(not calls.StartCommoditiesPurchase)
assert(#visibleRows(history) == 0 and visibleText("Copper Ore\n다음 구매 18개 · 총액 |Ttest-coins-685:12|t"))
inputs[1]:SetFocus()
pressSpace("AnyUp")
inputs[1]:ClearFocus()
pressSpace("AnyDown")
assert(not calls.StartCommoditiesPurchase)
pressSpace("AnyUp")
assert(calls.StartCommoditiesPurchase == 1 and results:GetDataProviderSize() == 8)
advance(0)
assert(#visibleRows(search) == 0 and findButton(stopLabel).enabled)
assert(not findButton("즉시 구매"):IsEnabled() and not spaceBinding, "A pending purchase must release Space")
assert(#visibleRows(history) == 0 and visibleText("서버 견적을 기다리는 중…", history))
assert(calls.StartCommoditiesPurchase == 1 and not calls.ConfirmCommoditiesPurchase)
assert(callArgs.StartCommoditiesPurchase[1] == 2770 and callArgs.StartCommoditiesPurchase[2] == 18)
click("Other")
assert(not panel:IsShown() and not spaceBinding)
fire("COMMODITY_PRICE_UPDATED", 39, 685)
assert(calls.CancelCommoditiesPurchase == 1 and not calls.ConfirmCommoditiesPurchase)
click(addonTabLabel)
fire("AUCTION_HOUSE_CLOSED")
assert(not ForeverBidWatchPanel:IsShown() and not spaceBinding and not calls.ConfirmCommoditiesPurchase)
commodityResults = originalCommodityResults

-- A stale selected item ID falls back to the first condition.
commodityResults = { commodityResults[1], { unitPrice = 40, quantity = 1 }, { unitPrice = 30, quantity = 30 } }
ForeverBidWatchDB.watches = { { id = 2770, cap = 100 } }
ForeverBidWatchDB.lastSelectedItemID = 12345
fire("AUCTION_HOUSE_SHOW")
click(addonTabLabel)
assert(inputs[1]:GetText() == "Copper Ore" and inputs[3]:GetNumber() == 1
    and ForeverBidWatchDB.lastSelectedItemID == 2770 and ForeverBidWatchDB.watches[1].cap == 100)
click("구매 감시 시작")
assert(findButton(stopLabel).enabled)
advance(0.66)
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
advance(0.66)
fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2770)
advance(1)
assert(calls.SendBrowseQuery == 2 and calls.SendSearchQuery == 3)
click(stopLabel)
assert(findButton("구매 감시 시작").enabled, "Stopping must enable Start while the old search is awaiting a reply")
fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2770)
assert(findButton(stopLabel).enabled == false)
local refreshedRows = visibleRows(search)
assert(#refreshedRows == 2 and refreshedRows[1].amount:GetText() == "|Ttest-coins-20:12|t")
assert(refreshedRows[2].amount:GetText() == "|Ttest-coins-30:12|t")
results:ScrollToEnd()
assert(refreshedRows[2].amount:GetText() == "|Ttest-coins-40:12|t")
results:ScrollToBegin()
local manualResult = refreshedRows[2]
manualResult.scripts.OnClick(manualResult)
assert(visibleText("Copper Ore\n구매 수량 (최대 5개)"), "최대 구매 수량은 총액 상한가를 반영해야 합니다.")
purchaseQuantity:SetNumber(6)
click("구매 확인")
assert(#visibleRows(history) == 0 and visibleText("즉시구매 총액이 상한가를 초과합니다.", history))
purchaseQuantity:SetNumber(5)
click("구매 확인")
assert(findButton(stopLabel).enabled == false)
assert(calls.StartCommoditiesPurchase == 2 and not calls.ConfirmCommoditiesPurchase)
assert(callArgs.StartCommoditiesPurchase[2] == 5)
fire("COMMODITY_PRICE_UPDATED", 20, 100)
assert(not calls.ConfirmCommoditiesPurchase and findButton(stopLabel).enabled == false)
click("구매 확정")
assert(calls.ConfirmCommoditiesPurchase == 1)
assert(#visibleRows(history) == 0 and not visibleText("서버 견적을 확인한 뒤 구매를 확정하세요.", history))
fire("COMMODITY_PURCHASED", 2770, 5)
assert(visibleText("구매 완료") and visibleRows(history)[1].amount:GetText() == "|Ttest-coins-20:12|t")
assert(visibleRows(history)[1].count:GetText() == "5")
assert(visibleRows(history)[1].seller:GetText() == "CopperSmith")
assert(findButton(stopLabel).enabled == false)

-- A double-click buys only the clicked row, even when another row is cheaper.
local gear = {
    { auctionID = 7, buyoutAmount = 60, quantity = 1, owners = { "GearSmith" }, totalNumberOfOwners = 1 },
    { auctionID = 8, buyoutAmount = 35, quantity = 2 },
    { auctionID = 9, buyoutAmount = 130, quantity = 1 },
}
C_AuctionHouse.HasFullItemSearchResults = function() return true end
C_AuctionHouse.GetNumItemSearchResults = function() return #gear end
C_AuctionHouse.GetItemSearchResultInfo = function(_, index) return gear[index] end
click("구매 감시 시작")
advance(1)
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
advance(1)
fire("ITEM_SEARCH_RESULTS_UPDATED", key)
local matches = visibleRows(search)
assert(#matches == 2 and #visibleRows(history) == 1)
local chosen = matches[2]
assert(chosen.data.auctionID == 7)
chosen.scripts.OnClick(chosen)
assert(not calls.PlaceBid)
assert(not visibleText("검색 중…"))
advance(0.66)
assert(visibleText("검색 중…"):GetParent() == search)
assert(findButton("즉시 구매").enabled and visibleRows(search)[2].data.auctionID == 7)
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
assert(not visibleText("검색 중…"))
advance(1)
assert(visibleText("검색 중…"):GetParent() == search)
assert(#visibleRows(search) == 0 and not findButton("즉시 구매"):IsEnabled() and not spaceBinding)
pressSpace("AnyUp")
assert(not calls.PlaceBid, "Expired search rows must not be purchasable with Space")
gear[1].buyoutAmount = 55
fire("ITEM_SEARCH_RESULTS_UPDATED", key)
chosen = visibleRows(search)[2]
assert(chosen.data.price == 55 and findButton("즉시 구매"):IsEnabled() and spaceBinding)
assert(not visibleText("검색 중…"))
userInput = true
chosen.scripts.OnDoubleClick(chosen, "LeftButton")
assert(not calls.PlaceBid, "A double-click must not buy a row that changed after the first click")
chosen.scripts.OnClick(chosen)
chosen.scripts.OnDoubleClick(chosen, "RightButton")
assert(not calls.PlaceBid)
chosen.scripts.OnDoubleClick(chosen, "LeftButton")
chosen.scripts.OnDoubleClick(chosen, "LeftButton")
userInput = nil
assert(calls.PlaceBid == 1 and callArgs.PlaceBid[1] == 7 and callArgs.PlaceBid[2] == 55)
ERR_AUCTION_WON_S = "%s 경매에 낙찰되었습니다."
fire("CHAT_MSG_SYSTEM", "Copper Ore 경매에 낙찰되었습니다.")
advance(0)
assert(visibleRows(history)[1].state:GetText() == "구매 완료" and #visibleRows(history) == 2)
fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 7)
advance(0)
assert(#visibleRows(history) == 2)
assert(visibleRows(history)[1].count:GetText() == "1")
assert(visibleRows(history)[1].seller:GetText() == "GearSmith")
assert(findButton(stopLabel).enabled and not findButton("구매 감시 시작").enabled)
table.remove(gear, 1)
advance(1)
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
advance(1)
fire("ITEM_SEARCH_RESULTS_UPDATED", key)
assert(spaceBinding, "Space must rebind when another listing becomes buyable")
pressSpace("AnyUp")
assert(calls.PlaceBid == 2 and callArgs.PlaceBid[1] == 8 and callArgs.PlaceBid[2] == 35)
fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 8)
advance(0)
assert(visibleRows(history)[1].count:GetText() == "2" and visibleRows(history)[1].amount:GetText() == "|Ttest-coins-18:12|t")
assert(findButton(stopLabel).enabled)
assert(not spaceBinding)
click(stopLabel)

local savedRow = visibleRows(conditions)[1]
savedRow.scripts.OnClick(savedRow)
assert(inputs[1]:GetText() == "Copper Ore" and inputs[3]:GetNumber() == 1)
click("삭제")
assert(#ForeverBidWatchDB.watches == 0 and #visibleRows(search) == 0 and #visibleRows(history) == 3)
assert(findButton("구매 감시 시작").enabled == false and ForeverBidWatchDB.lastSelectedItemID == nil)
assert(visibleText("구매 완료"))

-- Reopening the tab restores a selection on a later page without querying.
for index = 1, 12 do ForeverBidWatchDB.watches[index] = { id = index, cap = 100 } end
ForeverBidWatchDB.lastSelectedItemID = 11
local previousBrowseCount = calls.SendBrowseQuery
click("Other")
click(addonTabLabel)
assert(inputs[1]:GetText() == "Item 11" and visibleText("Item 11"))
assert(inputs[3]:GetNumber() == 1)
assert(calls.SendBrowseQuery == previousBrowseCount)
assert(intervalInput:GetNumber() == 650)

click("새 조건")
inputs[1]:SetText("Copper")
click("검색")
assert(findButton(stopLabel).enabled == false)
advance(1)
assert(callArgs.SendBrowseQuery[1].searchString == "Copper")
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
assert(menu["Copper Ore"])
menu["Copper Ore"]()
assert(inputs[1]:GetText() == "Copper Ore")
inputs[3]:SetNumber(1)
intervalInput:SetNumber(900)
click("저장")
assert(ForeverBidWatchDB.watches[13].intervalMs == 900)
assert(ForeverBidWatchDB.watches[13].id == 2770)

click("새 조건")
assert(intervalInput:GetNumber() == 650)
inputs[1]:SetText("Item 15")
inputs[3]:SetNumber(1)
C_AuctionHouse.GetBrowseResults = function() return { { itemKey = { itemID = 15 } } } end
click("저장")
advance(1)
assert(callArgs.SendBrowseQuery[1].searchString == "Item 15")
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
assert(ForeverBidWatchDB.watches[14].id == 15 and inputs[1]:GetText() == "Item 15")

-- A missing purchase reply must leave the selected item available for monitoring.
C_AuctionHouse.GetBrowseResults = function() return { { itemKey = key } } end
commodityResults = { { unitPrice = 20, quantity = 5 } }
ForeverBidWatchDB.lastSelectedItemID = key.itemID
click("Other")
click(addonTabLabel)
assert(intervalInput:GetNumber() == 900)
local beforeWatch = calls.SendBrowseQuery
click("구매 감시 시작")
advance(0.89)
assert(calls.SendBrowseQuery == beforeWatch)
advance(0.11)
assert(calls.SendBrowseQuery == beforeWatch + 1)
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
advance(1)
fire("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID)
click("즉시 구매")
fire("COMMODITY_PRICE_UPDATED", 20, 100)
advance(0)
assert(calls.ConfirmCommoditiesPurchase == 2)
advance(0.64)
assert(not visibleText("응답 오류"))
advance(0.02)
assert(visibleText("응답 오류") and findButton(stopLabel).enabled)
local delayedReceipt = visibleRows(history)[1]
fire("AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION", "Other Ore", 5)
assert(delayedReceipt.state:GetText() == "응답 오류")
ERR_AUCTION_COMMODITY_WON_S = "%s %d개 경매에 낙찰되었습니다."
fire("CHAT_MSG_SYSTEM", "Copper Ore 2개 경매에 입찰했습니다.")
fire("CHAT_MSG_SYSTEM", "Copper Ore 6개 경매에 낙찰되었습니다.")
fire("CHAT_MSG_SYSTEM", "|Hitem:99|h[Copper Ore]|h 2개 경매에 낙찰되었습니다.")
assert(delayedReceipt.state:GetText() == "응답 오류")
fire("CHAT_MSG_SYSTEM", link .. " 2개 경매에 낙찰되었습니다.")
assert(delayedReceipt.state:GetText() == "구매 완료")
do
    local records = table.concat(ForeverBidWatchDB.debugLog.entries, "\n")
    assert(records:find("intervalMs=900", 1, true) and records:find("gapMs=", 1, true))
    assert(not records:find("[RESPONSE]", 1, true) and not records:find("[API_RETURN]", 1, true))
    assert(records:find("[CONFIRM] order=", 1, true))
    assert(records:find("[CHAT] event=CHAT_MSG_SYSTEM", 1, true))
    assert(not records:find("입찰했습니다", 1, true))
    local order = assert(records:match("%[TIMEOUT%] order=(%d+) stage=buying elapsedMs=650"))
    assert(records:find("result=late order=" .. order .. " item=2770 quantity=2", 1, true))
    assert(records:find("[LATE_SUCCESS] order=" .. order, 1, true))
end
fire("AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION", "Copper Ore", 2)
assert(delayedReceipt.state:GetText() == "구매 완료")
advance(0.25)
assert(visibleText("검색 중…"):GetParent() == search)
fire("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID)
assert(findButton(stopLabel).enabled and #visibleRows(search) == 1)
assert(findButton("즉시 구매").enabled and spaceBinding and calls.ConfirmCommoditiesPurchase == 2)
local historyCount = #visibleRows(history)
fire("COMMODITY_PURCHASED", key.itemID, 2)
assert(#visibleRows(history) == historyCount)
commodityResults[1].quantity = 7
advance(0.91)
fire("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID)
assert(findButton("즉시 구매").enabled and findButton(stopLabel).enabled and #visibleRows(history) > 0)
click("즉시 구매")
advance(0)
assert(#visibleRows(search) == 0 and callArgs.StartCommoditiesPurchase[2] == 7)
assert(#visibleRows(history) > 0 and visibleText("서버 견적을 기다리는 중…"))
assert(not visibleText("서버 견적을 기다리는 중…", history))
fire("COMMODITY_PRICE_UPDATED", 20, 140)
advance(0)
assert(#visibleRows(history) > 0 and not visibleText("서버 견적을 기다리는 중…", history))
fire("COMMODITY_PURCHASE_SUCCEEDED")
advance(0.66)
local latestReceipt = visibleRows(history)[1]
assert(latestReceipt.state:GetText() == "구매 완료")
assert(latestReceipt.amount:GetText() == "|Ttest-coins-20:12|t" and latestReceipt.count:GetText() == "7")
assert(not latestReceipt.scripts.OnEnter and not latestReceipt.scripts.OnLeave)
assert(visibleRows(conditions)[1].scripts.OnEnter)
assert(findButton(stopLabel).enabled and calls.ConfirmCommoditiesPurchase == 3)
advance(0.25)
fire("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID)
click(stopLabel)
assert(not visibleText("검색 중…"))

local refreshedListing = visibleRows(search)[1]
refreshedListing.scripts.OnClick(refreshedListing)
purchaseQuantity:SetNumber(8)
click("구매 확인")
local receipts = visibleRows(history)
assert(#receipts > 0 and visibleText("구매 가능 범위에서 수량을 입력하세요."), "Validation must leave purchase results visible")
assert(not visibleText("구매 가능 범위에서 수량을 입력하세요.", history))
local historyScroll = receipts[1]:GetParent()
assert(historyScroll:GetDataProviderSize() == #receipts)
local historyEntries = {}
for index, row in ipairs(receipts) do historyEntries[index] = row.data end
local longHistory = {}
for index = 1, 10 do longHistory[index] = historyEntries[index] or historyEntries[2] end
historyScroll:SetDataProvider(CreateDataProvider(longHistory))
assert(#visibleRows(history) == 9)
local newest = receipts[1].data
historyScroll:ScrollToEnd()
assert(visibleRows(history)[1].data ~= newest)
historyScroll:SetDataProvider(CreateDataProvider(historyEntries))
for _, frame in ipairs(frames) do
    assert(frame:GetParent() ~= history or (frame.text ~= "‹" and frame.text ~= "›"))
end

click("구매 감시 시작")
local savedCount = #ForeverBidWatchDB.watches
click("모두 삭제")
assert(historyScroll:GetDataProviderSize() == 0 and #visibleRows(history) == 0)
assert(visibleText("아직 구매 결과가 없습니다.", history) and not findButton("모두 삭제").enabled)
assert(findButton(stopLabel).enabled and #ForeverBidWatchDB.watches == savedCount)
commodityResults = { { unitPrice = 20, quantity = 12 }, { unitPrice = 101, quantity = 10 } }
advance(1)
fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
advance(1)
fire("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID)
click("즉시 구매")
assert(callArgs.StartCommoditiesPurchase[2] == 12)
advance(0.4)
fire("COMMODITY_PRICE_UPDATED", 20, 240)
advance(0.26)
commodityResults = { { unitPrice = 15, quantity = 4 } }
fire("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID)
assert(callArgs.ConfirmCommoditiesPurchase[2] == 12 and historyScroll:GetDataProviderSize() == 0)
assert(not spaceBinding and not findButton("즉시 구매"):IsEnabled())
fire("COMMODITY_PURCHASE_SUCCEEDED")
advance(0.66)
assert(historyScroll:GetDataProviderSize() == 1 and visibleRows(history)[1].state:GetText() == "구매 완료")
assert(visibleRows(history)[1].count:GetText() == "12")
advance(0.15)
fire("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID)
assert(spaceBinding and findButton("즉시 구매"):IsEnabled())
assert(visibleText("Copper Ore\n다음 구매 4개 · 총액 |Ttest-coins-60:12|t"))
assert(not visibleText("검색 중…", search))

pcall = luaPcall
debugCommand("clear")
assert(ForeverBidWatchDB.debugEnabled and ForeverBidWatchDB.debugLog.sequence == 0)
for i = 1, 10005 do addon.Log("TEST", "n", i) end
local ring = ForeverBidWatchDB.debugLog
assert(#ring.entries == 10000 and ring.entries[6]:match("n=6$"))
local lines = debugCommand("show")
assert(#lines == 21 and lines[1]:match("n=9986$") and lines[20]:match("n=10005$"))
addon.InitDebug(ForeverBidWatchDB, version)
assert(ring.entries[6]:find("[SESSION]", 1, true))
debugCommand("off")
local count = ring.sequence
addon.Log("IGNORED")
assert(not ForeverBidWatchDB.debugEnabled and ring.sequence == count)
debugCommand("clear")
assert(#ForeverBidWatchDB.debugLog.entries == 0 and ForeverBidWatchDB.watches[1])
print("Panel workflow tests passed")
