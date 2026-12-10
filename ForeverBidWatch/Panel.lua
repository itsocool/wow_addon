local addonName, addon = ...
local api = C_AuctionHouse
local tabLibrary = LibStub("LibAHTab-1-0")

local function button(parent, title, width, x, y, click)
    local control = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    control:SetSize(width, 24)
    control:SetPoint("TOPLEFT", x, y)
    control:SetText(title)
    control:SetScript("OnClick", click)
    return control
end

local function text(parent, x, y, width, template)
    local label = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
    label:SetPoint("TOPLEFT", x, y)
    label:SetWidth(width)
    label:SetJustifyH("LEFT")
    return label
end

local function editBox(parent, width, x, y, digits, length, name, template)
    local edit = CreateFrame("EditBox", name, parent, template or "InputBoxTemplate")
    edit:SetSize(width, 24)
    edit:SetPoint("TOPLEFT", x, y)
    edit:SetAutoFocus(false)
    edit:SetNumeric(digits)
    edit:SetMaxLetters(length)
    edit:SetScript("OnEscapePressed", edit.ClearFocus)
    return edit
end

local function price(copper)
    return C_CurrencyInfo.GetCoinTextureString(copper, 12)
end

local function itemName(id)
    local name = C_Item.GetItemNameByID(id)
    if name and name ~= "" then return name end
end

local engine
local panel = CreateFrame("Frame", "ForeverBidWatchPanel", UIParent, "InsetFrameTemplate")
panel:Hide()

local function attachTab()
    if not AuctionHouseFrame or tabLibrary:DoesIDExist(addonName) then return end
    panel:SetParent(AuctionHouseFrame)
    panel:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPLEFT", 10, -29)
    panel:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "BOTTOMRIGHT", -10, 31)
    tabLibrary:CreateTab(addonName, panel, addonName, "포에버 경매장 구매 도우미")
end

local function section(title, width, height, x, y)
    local frame = CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
    frame:SetSize(width, height)
    frame:SetPoint("TOPLEFT", x, y)
    text(frame, 12, -12, width - 28, "GameFontNormalLarge"):SetText(title)
    return frame
end

local function band(parent, x, y, width, height)
    local texture = parent:CreateTexture(nil, "BACKGROUND")
    texture:SetPoint("TOPLEFT", x, y)
    texture:SetSize(width, height)
    texture:SetColorTexture(0.52, 0.39, 0.23, 0.2)
    return texture
end

local conditions = section("구매 조건", 228, 440, 7, -7)
local search = section("검색 결과", 530, 261, 243, -7)
local searchActivity = text(search, 361, -13, 56, "GameFontNormalSmall")
searchActivity:SetText("검색 중…")
searchActivity:Hide()
local history = section("구매 결과", 530, 171, 243, -276)
local status = text(panel, 15, -454, 635)
status:SetMaxLines(2)
local version = C_AddOns.GetAddOnMetadata(addonName, "Version")
if version and version ~= "" then
    local versionLabel = text(panel, 660, -455, 104, "GameFontNormalSmall")
    versionLabel:SetJustifyH("RIGHT")
    versionLabel:SetText("v" .. version)
end

local render
local rowHeight = 23

local function setupRow(row, amountX, amountWidth, onClick)
    row.selection = row:CreateTexture(nil, "BACKGROUND", nil, 1)
    row.selection:SetAllPoints()
    row.selection:SetColorTexture(1, 0.72, 0.24, 0.2)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetPoint("TOPLEFT", 4, -3)
    row.icon:SetSize(17, 17)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    row.name = text(row, 27, -4, amountX - 33)
    row.name:SetWordWrap(false)
    row.amount = text(row, amountX, -4, amountWidth, "GameFontNormalSmall")
    row.amount:SetJustifyH("RIGHT")
    row.amount:SetWordWrap(false)
    if onClick then row:SetScript("OnClick", function(self) onClick(self.data) end) end
    row:SetScript("OnEnter", function(self)
        local data = self.data
        if not data then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(data.link or ("item:" .. data.id))
        if data.message then GameTooltip:AddLine(data.message, 1, 0.82, 0, true) end
        if data.quantity and data.requestedQuantity then
            GameTooltip:AddLine(string.format("체결 수량 %d개", data.quantity))
        elseif data.status == "완료" then
            GameTooltip:AddLine("체결 수량 미확인")
        end
        if data.total then
            GameTooltip:AddLine("체결 총액 " .. price(data.total))
        elseif data.requestedTotal then
            GameTooltip:AddLine("요청 총액 " .. price(data.requestedTotal))
        end
        if data.seller then
            local label = data.sellerEstimated and "예상 판매자 " or "판매자 "
            GameTooltip:AddLine(label .. data.seller, 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function bindRow(row, data)
    row.data = data
    if data then
        row.name:SetText(data.link or data.name or itemName(data.id) or ("아이템 #" .. data.id))
        row.icon:SetTexture(C_Item.GetItemIconByID(data.id) or 134400)
    end
end

local function makeList(parent, width, top, count, amountX, amountWidth, onClick)
    local list = { page = 1, pages = 1, rows = {} }
    local body = CreateFrame("Frame", nil, parent)
    body:SetPoint("TOPLEFT", 8, top)
    body:SetSize(width, count * rowHeight)
    list.empty = text(body, 0, -18, width, "GameFontDisable")
    list.empty:SetJustifyH("CENTER")

    local function turnPage(step)
        local page = math.max(1, math.min(list.page + step, list.pages))
        if page == list.page then return end
        list.page = page
        render()
    end

    local pagerY = top - count * rowHeight - 3
    local middle = 8 + width / 2
    list.previous = button(parent, "‹", 28, middle - 63, pagerY, function() turnPage(-1) end)
    list.next = button(parent, "›", 28, middle + 35, pagerY, function() turnPage(1) end)
    list.counter = text(parent, middle - 33, pagerY - 5, 66, "GameFontHighlightSmall")
    list.counter:SetJustifyH("CENTER")
    body:EnableMouseWheel(true)
    body:SetScript("OnMouseWheel", function(_, delta) turnPage(delta > 0 and -1 or 1) end)

    for index = 1, count do
        local row = CreateFrame("Button", nil, body)
        row:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
        row:SetSize(width, rowHeight)
        if index % 2 == 1 then band(row, 0, 0, width, rowHeight) end
        setupRow(row, amountX, amountWidth, onClick)
        list.rows[index] = row
    end
    return list
end

local function showList(list, entries, emptyMessage, bind)
    list.pages = math.max(1, math.ceil(#entries / #list.rows))
    list.page = math.min(list.page, list.pages)
    list.previous:SetEnabled(list.page > 1)
    list.next:SetEnabled(list.page < list.pages)
    list.counter:SetText(string.format("%d / %d", list.page, list.pages))
    list.empty:SetText(emptyMessage)
    list.empty:SetShown(#entries == 0)
    for index, row in ipairs(list.rows) do
        local data = entries[(list.page - 1) * #list.rows + index]
        bindRow(row, data)
        row:SetShown(data ~= nil)
        if data then bind(row, data) end
    end
end

band(conditions, 8, -33, 212, 19)
text(conditions, 14, -36, 88, "GameFontNormalSmall"):SetText("아이템")
local capHeader = text(conditions, 116, -36, 100, "GameFontNormalSmall")
capHeader:SetJustifyH("RIGHT")
capHeader:SetText("단가 상한가")

band(conditions, 8, -267, 212, 1)
text(conditions, 12, -282, 126, "GameFontNormalSmall"):SetText("아이템 이름")
local itemInput = editBox(conditions, 132, 16, -305, false, 512, addonName .. "ItemInput", "SearchBoxTemplate")
text(conditions, 14, -333, 74, "GameFontNormalSmall"):SetText("골드")
text(conditions, 99, -333, 49, "GameFontNormalSmall"):SetText("실버")
text(conditions, 157, -333, 49, "GameFontNormalSmall"):SetText("코퍼")
local goldInput = editBox(conditions, 72, 16, -348, true, 7)
local silverInput = editBox(conditions, 45, 101, -348, true, 2)
local copperInput = editBox(conditions, 45, 159, -348, true, 2)
text(conditions, 14, -386, 65, "GameFontNormalSmall"):SetText("구매 수량")
local targetInput = editBox(conditions, 54, 75, -380, false, 16)
local keepWatching = CreateFrame("CheckButton", addonName .. "KeepWatching", conditions, "UICheckButtonTemplate")
keepWatching:SetSize(24, 24)
keepWatching:SetPoint("TOPLEFT", 134, -380)
text(conditions, 159, -386, 59, "GameFontNormalSmall"):SetText("목표 반복")
local conditionInputs = { itemInput, goldInput, silverInput, copperInput, targetInput }

local purchase = CreateFrame("Frame", nil, search)
purchase:SetPoint("TOPLEFT", 8, -204)
purchase:SetSize(514, 48)
band(purchase, 0, 0, 514, 1)
local purchaseText = text(purchase, 5, -9, 239)
purchaseText:SetMaxLines(2)
local quantity = editBox(purchase, 62, 253, -10, true, 9)
quantity:SetNumber(1)

local editing, selected, inputItemID, inputItemText
local function isBusy()
    return engine.scan or engine.order or engine.watch
end

local function clearCondition()
    editing, inputItemID, inputItemText = nil, nil, nil
    keepWatching:SetChecked(false)
    for _, input in ipairs(conditionInputs) do
        input:SetText("")
        input:ClearFocus()
    end
end

local function setItemInput(id, name)
    inputItemID = id
    inputItemText = name or itemName(id)
    if not inputItemText then
        inputItemText = tostring(id)
        C_Item.RequestLoadItemDataByID(id)
    end
    itemInput:SetText(inputItemText)
end

local function editCondition(data)
    editing = data
    ForeverBidWatchDB.lastSelectedItemID = data.id
    setItemInput(data.id)
    goldInput:SetNumber(math.floor(data.cap / 10000))
    silverInput:SetNumber(math.floor(data.cap / 100) % 100)
    copperInput:SetNumber(data.cap % 100)
    targetInput:SetText(data.quantity and string.format("%.0f", data.quantity) or "")
    keepWatching:SetChecked(data.keepWatching == true)
    render()
end

local conditionList = makeList(conditions, 212, -53, 8, 114, 94, function(data)
    if not isBusy() then editCondition(data) end
end)

local function restoreCondition()
    local watches = ForeverBidWatchDB.watches
    local index = 1
    for position, data in ipairs(watches) do
        if data.id == ForeverBidWatchDB.lastSelectedItemID then
            index = position
            break
        end
    end
    conditionList.page = math.ceil(index / #conditionList.rows)
    if watches[index] then
        editCondition(watches[index])
    else
        ForeverBidWatchDB.lastSelectedItemID = nil
        clearCondition()
        render()
    end
end

local function canSelectResult(data)
    return data and data.buyable and not engine:IsPurchasePending(data.listing or data)
end

local function selectResult(data)
    if isBusy() or not canSelectResult(data) then return end
    selected = data
    quantity:SetNumber(1)
    render()
end

local function resultCandidate(condition, data)
    if not canSelectResult(data) then return end
    local candidate = engine:GetCandidate(condition, data.listing or data)
    if candidate and data.listing and (candidate.total ~= data.price or candidate.quantity ~= data.quantity) then
        return
    end
    return candidate
end

local scrollWidth = 492
local function makeScrollList(parent, height)
    local list = CreateFrame("Frame", nil, parent, "WowScrollBoxList")
    list:SetPoint("TOPLEFT", 8, -53)
    list:SetSize(scrollWidth, height)
    local scrollBar = CreateFrame("EventFrame", nil, parent, "MinimalScrollBar")
    scrollBar:SetPoint("TOPLEFT", 506, -54)
    scrollBar:SetHeight(height - 2)
    local empty = text(parent, 8, -71, scrollWidth, "GameFontDisable")
    empty:SetJustifyH("CENTER")
    return list, scrollBar, empty
end

local historyRowCount = 4
local historyList, historyScrollBar, historyEmpty = makeScrollList(history, historyRowCount * rowHeight)
local scrollHistoryOnRender
local clearHistory = button(history, "모두 삭제", 90, 426, -7, function()
    historyList:ScrollToBegin(ScrollBoxConstants.NoScrollInterpolation)
    engine:ClearPurchaseResults()
end)
clearHistory:SetEnabled(false)

local sellerX = 152

local function listHeader(parent, priceX, priceWidth, priceLabel, quantityX, quantityLabel)
    band(parent, 8, -33, 514, 19)
    text(parent, 14, -36, 140, "GameFontNormalSmall"):SetText("아이템")
    local heading = text(parent, priceX + 8, -36, priceWidth, "GameFontNormalSmall")
    heading:SetJustifyH("RIGHT")
    heading:SetText(priceLabel)
    text(parent, quantityX + 8, -36, 54, "GameFontNormalSmall"):SetText(quantityLabel or "수량")
end

listHeader(search, 265, 151, "가격", 448)
listHeader(history, 274, 82, "요청 단가", 362, "요청 수량")
text(history, sellerX + 8, -36, 116, "GameFontNormalSmall"):SetText("판매자")
local historyStateHeader = text(history, 424, -36, 76, "GameFontNormalSmall")
historyStateHeader:SetJustifyH("CENTER")
historyStateHeader:SetText("상태")

local function buyResult(row, mouseButton)
    if mouseButton ~= "LeftButton" then return end
    local listing = row.clickedResult
    row.clickedResult = nil
    if not listing or listing ~= row.data or not panel:IsVisible() then return end
    for _, condition in ipairs(ForeverBidWatchDB.watches) do
        if condition.id == listing.id then
            local candidate = resultCandidate(condition, listing)
            if candidate and engine:BuyOffer(candidate) then scrollHistoryOnRender = true end
            return
        end
    end
end

local resultList, resultScrollBar, resultsEmpty = makeScrollList(search, 6 * rowHeight)

local function bindResultRow(row, data)
    if row.data ~= data then row.clickedResult = nil end
    bindRow(row, data)
    row.stripe:SetShown(row:GetOrderIndex() % 2 == 1)
    row.amount:SetText(price(math.ceil(data.unitPrice)))
    row.count:SetText(tostring(data.quantity))
    row.selection:SetShown(data == selected)
    row:SetEnabled(canSelectResult(data) and (not isBusy() or (engine.watch ~= nil and resultCandidate(editing, data) ~= nil)))
end

local resultView = CreateScrollBoxListLinearView()
resultView:SetElementExtent(rowHeight)
resultView:SetElementInitializer("Button", function(row, data)
    if not row.count then
        row.stripe = band(row, 0, 0, scrollWidth, rowHeight)
        setupRow(row, 265, 151)
        row.count = text(row, 448, -4, 44, "GameFontHighlightSmall")
        row:SetScript("OnClick", function(self)
            self.clickedResult = self.data
            selectResult(self.data)
        end)
        row:SetScript("OnDoubleClick", buyResult)
    end
    bindResultRow(row, data)
end)
ScrollUtil.InitScrollBoxListWithScrollBar(resultList, resultScrollBar, resultView)
local displayedResults = {}

local function sameResultRows(entries)
    if #entries ~= #displayedResults then return false end
    for index, row in ipairs(entries) do
        if row ~= displayedResults[index] then return false end
    end
    return true
end

local function showResults(entries, emptyMessage)
    resultsEmpty:SetText(emptyMessage)
    resultsEmpty:SetShown(#entries == 0)
    if sameResultRows(entries) then
        resultList:ForEachFrame(bindResultRow)
        return
    end
    displayedResults = entries
    local retainScroll = #entries > 0 and ScrollBoxConstants.RetainScrollPosition
    resultList:SetDataProvider(CreateDataProvider(entries), retainScroll)
end

local function bindHistoryRow(row, data)
    bindRow(row, data)
    row.seller:SetText(data.seller or "미확인")
    row.stripe:SetShown(row:GetOrderIndex() % 2 == 1)
    local complete = data.status == "완료"
    row.amount:SetText(price(data.requestedUnitPrice))
    row.count:SetText(tostring(data.requestedQuantity))
    row.selection:Hide()
    row.state:SetText(complete and "구매 완료" or data.reason or data.status or "")
    if complete then
        row.state:SetTextColor(0.51, 0.85, 0.48)
    else
        row.state:SetTextColor(1, 0.8, 0.49)
    end
end

local historyView = CreateScrollBoxListLinearView()
historyView:SetElementExtent(rowHeight)
historyView:SetElementInitializer("Button", function(row, data)
    if not row.count then
        row.stripe = band(row, 0, 0, scrollWidth, rowHeight)
        setupRow(row, 274, 82)
        row.name:SetWidth(sellerX - 33)
        row.seller = text(row, sellerX, -4, 116, "GameFontHighlightSmall")
        row.seller:SetWordWrap(false)
        row.count = text(row, 362, -4, 50, "GameFontHighlightSmall")
        row.count:SetJustifyH("CENTER")
        row.state = text(row, 416, -4, 76, "GameFontHighlightSmall")
        row.state:SetJustifyH("CENTER")
    end
    bindHistoryRow(row, data)
end)
ScrollUtil.InitScrollBoxListWithScrollBar(historyList, historyScrollBar, historyView)

local displayedReceipts, displayedReceiptCount
local function showHistory(note)
    local receipts = engine.quickResults
    local count = #receipts
    historyEmpty:SetText(note or "아직 구매 결과가 없습니다.")
    historyEmpty:SetShown(count == 0)
    clearHistory:SetEnabled(count > 0)
    if receipts == displayedReceipts and count == displayedReceiptCount then
        historyList:ForEachFrame(bindHistoryRow)
        return
    end
    displayedReceipts, displayedReceiptCount = receipts, count
    local rows = {}
    for index, receipt in ipairs(receipts) do rows[index] = receipt end
    historyList:SetDataProvider(CreateDataProvider(rows), ScrollBoxConstants.RetainScrollPosition)
end

local function conditionsChanged(message)
    engine.results, engine.partial, engine.batch, selected = {}, nil, nil, nil
    engine:Update(message)
end

local function saveCondition(id, draft)
    local watches = ForeverBidWatchDB.watches
    local index = #watches + 1
    for position, watch in ipairs(watches) do
        if watch.id == id then
            index = position
            break
        end
    end
    draft.id = id
    watches[index] = draft
    conditionList.page = math.ceil(index / #conditionList.rows)
    C_Item.RequestLoadItemDataByID(id)
    for _, input in ipairs(conditionInputs) do input:ClearFocus() end
    editCondition(watches[index])
    conditionsChanged("구매 조건을 저장했습니다.")
end

local function itemChoices(owner, keys, exactName, chooseExact)
    if not panel:IsVisible() then return end
    local items, exact = {}, {}
    for _, key in ipairs(keys) do
        local id = key.itemID
        local info = api.GetItemKeyInfo and api.GetItemKeyInfo(key)
        local name = itemName(id) or (info and info.itemName)
        if not name then C_Item.RequestLoadItemDataByID(id) end
        local item = { id = id, name = name }
        items[#items + 1] = item
        if exactName and name and name:lower() == exactName:lower() then exact[#exact + 1] = item end
    end
    if chooseExact and #exact == 1 then
        chooseExact(exact[1].id)
        return
    end
    if #items == 0 then
        engine:Update(exactName and "검색 결과가 없습니다." or "선택할 수 있는 경매장 즐겨찾기가 없습니다.")
        return
    end
    engine:Update("구매 조건에 넣을 품목을 선택하세요.")
    MenuUtil.CreateContextMenu(owner, function(_, root)
        if #items > 12 then root:SetScrollMode(240) end
        for _, item in ipairs(items) do
            local name = item.name or itemName(item.id)
            local label = name or ("아이템 #" .. item.id)
            if name and #exact > 1 and name:lower() == exactName:lower() then
                label = string.format("%s (#%d)", name, item.id)
            end
            root:CreateButton(label, function()
                if panel:IsVisible() and not isBusy() then setItemInput(item.id, name) end
            end)
        end
    end)
end

local function findInputItem(owner, draft)
    if isBusy() or engine.unanswered then return end
    local raw = itemInput:GetText()
    local input = raw:match("^%s*(.-)%s*$")
    local id = raw == inputItemText and inputItemID
        or tonumber(input:match("^%d+$") or input:match("|Hitem:(%d+)[:|]"))
    if id then
        if id < 1 or id > 2147483647 or not C_Item.GetItemInfoInstant(id) then
            engine:Update("올바른 아이템 이름을 입력하세요.")
        elseif draft then
            saveCondition(id, draft)
        else
            setItemInput(id)
        end
        return
    end
    if input == "" then
        engine:Update("아이템 이름을 입력하세요.")
        return
    end
    itemInput:ClearFocus()
    engine:FindItems(input, function(keys)
        if itemInput:GetText() ~= raw then return end
        local chooseExact
        if draft then chooseExact = function(itemID) saveCondition(itemID, draft) end end
        itemChoices(owner, keys, input, chooseExact)
    end)
end

local function saveWatch(owner)
    if isBusy() then return end
    local cap = goldInput:GetNumber() * 10000 + silverInput:GetNumber() * 100 + copperInput:GetNumber()
    if cap < 1 then
        engine:Update("상한가를 1코퍼 이상으로 입력하세요.")
        return
    end
    local quantityText = targetInput:GetText():match("^%s*(.-)%s*$")
    local target = quantityText:match("^%d+$") and tonumber(quantityText)
    if quantityText ~= "" and (not target or target < 1 or target > 9007199254740991) then
        engine:Update("구매 수량에 양의 정수를 입력하거나 빈칸으로 두세요.")
        return
    end
    findInputItem(owner, { cap = cap, quantity = target or nil, keepWatching = keepWatching:GetChecked() or nil })
end

local save = button(conditions, "저장", 62, 12, -410, saveWatch)
local findItem = button(conditions, "검색", 62, 154, -305, function(owner) findInputItem(owner) end)
local newCondition = button(conditions, "새 조건", 66, 80, -410, function()
    if isBusy() then return end
    clearCondition()
    itemInput:SetFocus()
    render()
end)
local remove = button(conditions, "삭제", 62, 152, -410, function()
    if isBusy() or not editing then return end
    local watches = ForeverBidWatchDB.watches
    for index, watch in ipairs(watches) do
        if watch == editing then
            table.remove(watches, index)
            restoreCondition()
            conditionsChanged("구매 조건을 삭제했습니다.")
            return
        end
    end
end)
for _, input in ipairs(conditionInputs) do
    input:SetScript("OnEnterPressed", function() saveWatch(save) end)
end
itemInput:SetScript("OnEnterPressed", function() findInputItem(findItem) end)

local favorites = button(conditions, "즐겨찾기", 77, 140, -274, function(owner)
    if isBusy() then return end
    if not api.FavoritesAreAvailable() or not api.HasFavorites() then
        engine:Update("선택할 수 있는 경매장 즐겨찾기가 없습니다.")
        return
    end
    engine:FindItems(nil, function(keys) itemChoices(owner, keys) end)
end)

local start = button(search, "구매 감시 시작", 122, 104, -7, function()
    if not editing then return end
    local name = itemName(editing.id)
    if not name then
        C_Item.RequestLoadItemDataByID(editing.id)
        engine:Update("품목 정보를 불러오는 중입니다. 잠시 후 다시 눌러 주세요.")
        return
    end
    selected = nil
    resultList:ScrollToBegin(ScrollBoxConstants.NoScrollInterpolation)
    engine:StartWatch({
        id = editing.id, name = name, cap = editing.cap, quantity = editing.quantity, keepWatching = editing.keepWatching,
    })
end)
local stop = button(search, "구매 감시 중지", 122, 234, -7, function()
    if engine.watch then engine:Stop(true) end
end)
stop:SetEnabled(false)
local function buyInstant()
    selected = nil
    if engine:BuyAll(ForeverBidWatchDB.watches) then scrollHistoryOnRender = true end
end
local instant = button(search, "즉시 구매", 101, 417, -7, buyInstant)

local shortcutName = addonName .. "InstantBuyShortcut"
local shortcut = CreateFrame("Button", shortcutName, panel)
shortcut:RegisterForClicks("AnyUp")
shortcut:SetScript("OnClick", function(_, _, down)
    if not down and engine and engine.open and panel:IsVisible() and instant:IsEnabled()
        and not InCombatLockdown() and not GetCurrentKeyBoardFocus() then
        buyInstant()
    end
end)

local shortcutOwner, shortcutBound
local function updateBuyShortcut()
    if InCombatLockdown() then return end
    local shouldBind = engine and engine.open and panel:IsVisible() and instant:IsEnabled()
    if shouldBind and not shortcutBound then
        if not shortcutOwner then
            shortcutOwner = CreateFrame("Frame", nil, UIParent, "SecureHandlerStateTemplate")
            -- Only a secure handler can release the override when combat starts.
            shortcutOwner:SetAttribute("_onstate-combat", [[ if newstate == "combat" then self:ClearBindings() end ]])
            RegisterStateDriver(shortcutOwner, "combat", "[combat] combat; nocombat")
        end
        SetOverrideBindingClick(shortcutOwner, true, "SPACE", shortcutName, "LeftButton")
        shortcutBound = true
    elseif not shouldBind and shortcutBound then
        ClearOverrideBindings(shortcutOwner)
        shortcutBound = nil
    end
end

local prepare = button(purchase, "구매 확인", 111, 328, -10, function()
    local order = engine.order
    if order then
        engine:Confirm()
    elseif selected then
        local count = quantity:GetNumber()
        if selected.listing and count > selected.available then
            engine:UpdatePurchase("구매 가능 범위에서 수량을 입력하세요.")
            return
        end
        engine:Prepare(selected.listing or selected, count)
    end
end)
local cancel = button(purchase, "취소", 65, 445, -10, function()
    if engine.order then engine:Cancel() else selected = nil; render() end
end)

local function showPurchase(order, candidate)
    local manual = not engine.watch and not (order and order.direct) and (order ~= nil or selected ~= nil)
    local result = manual and (order and order.result or selected) or (candidate and candidate.result)
    purchase:SetShown(result ~= nil)
    if not result then return end

    local label = result.link or result.name
    if not manual then
        label = string.format("%s\n다음 구매 %d개 · 총액 %s", label, candidate.quantity, price(candidate.total))
    elseif order then
        local total = order.total or order.estimate
        label = string.format("%s ×%d\n%s %s", label, order.quantity,
            order.total and "총액" or "예상", price(total))
    elseif result.listing then
        local maxQuantity = engine:MaxCommodityQuantity(result.listing, result.available)
        label = string.format("%s\n구매 수량 (최대 %d개)", label, maxQuantity)
    else
        label = string.format("%s\n총액 %s", label, price(result.price))
    end
    purchaseText:SetText(label)
    quantity:SetShown(manual and result.listing ~= nil and not order)
    prepare:SetShown(manual)
    cancel:SetShown(manual)
    prepare:SetText(order and "구매 확정" or "구매 확인")
    prepare:SetEnabled(not engine.scan and (not order or order.stage == "quoted"))
    cancel:SetEnabled(not order or (order.stage ~= "buying" and order.stage ~= "discard"))
end

render = function()
    if not engine or not ForeverBidWatchDB then return end
    local order, busy = engine.order, not not isBusy()
    local candidate = engine:GetBatchCandidate(ForeverBidWatchDB.watches)
    local job = engine.scan and engine.scan.watched and engine.scan.job
    searchActivity:SetShown(job and job.sent == true or false)
    save:SetEnabled(not busy)
    keepWatching:SetEnabled(not busy)
    newCondition:SetEnabled(not busy)
    remove:SetEnabled(not busy and editing ~= nil)
    favorites:SetEnabled(not busy and not engine.unanswered)
    findItem:SetEnabled(not busy and not engine.unanswered)
    start:SetEnabled(not busy and editing ~= nil and not engine.unanswered)
    stop:SetEnabled(engine.watch ~= nil)
    instant:SetEnabled(candidate ~= nil)
    updateBuyShortcut()

    showList(conditionList, ForeverBidWatchDB.watches, "등록된 구매 조건이 없습니다.", function(row, data)
        row.amount:SetText(price(data.cap))
        row.selection:SetShown(data == editing)
        row:SetEnabled(not busy)
    end)

    local listings = engine:VisibleResults()
    local selectionExists = false
    for _, result in ipairs(listings) do
        if selected == result then
            selectionExists = true
            break
        end
    end
    if not selectionExists then selected = nil end
    showResults(listings, engine.scan and "검색 중…" or "표시할 매물이 없습니다.")

    local purchaseNote = engine.purchaseNote
    showHistory(purchaseNote)
    if scrollHistoryOnRender then
        scrollHistoryOnRender = nil
        historyList:ScrollToBegin(ScrollBoxConstants.NoScrollInterpolation)
    end
    showPurchase(order, candidate)
    local message = engine.message or ""
    if purchaseNote and #engine.quickResults > 0 then
        status:SetText(purchaseNote)
    else
        status:SetText(message ~= purchaseNote and ((engine.partial and "일부 결과 · " or "") .. message) or "")
    end
end

local function hookRequests(names, commodityAction)
    for _, name in ipairs(names) do
        if api[name] then
            hooksecurefunc(api, name, function() engine:ExternalQuery(commodityAction, name) end)
        end
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
events:RegisterEvent("ITEM_DATA_LOAD_RESULT")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
for _, event in ipairs({
    "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
    "COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_ADDED",
    "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED",
    "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASED", "COMMODITY_PURCHASE_SUCCEEDED",
    "COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_SHOW_ERROR",
}) do
    events:RegisterEvent(event)
end

panel:SetScript("OnHide", function()
    updateBuyShortcut()
    for _, input in ipairs(conditionInputs) do input:ClearFocus() end
    quantity:ClearFocus()
    if engine then engine:Stop() end
end)
panel:SetScript("OnShow", function()
    if engine then restoreCondition() end
end)

local function insertItemLink(link)
    if panel:IsVisible() and itemInput:HasFocus() and not isBusy() and type(link) == "string"
        and link:find("|Hitem:", 1, true) then
        local id = tonumber(link:match("|Hitem:(%d+)[:|]"))
        if not id then return end
        setItemInput(id, itemName(id) or link:match("|h%[(.-)%]|h"))
        if StackSplitFrame and not StackSplitFrame:IsShown() then
            C_Timer.After(0, function()
                if panel:IsVisible() and StackSplitFrame:IsShown() then StackSplitFrame:Hide() end
            end)
        end
    end
end

events:SetScript("OnEvent", function(self, event, value, other)
    if event == "ADDON_LOADED" and value == addonName then
        ForeverBidWatchDB = ForeverBidWatchDB or {}
        ForeverBidWatchDB.watches = ForeverBidWatchDB.watches or {}
        engine = addon.NewAuction(api, C_Timer.After, GetMoney, render, {
            { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false },
        })
        hookRequests({
            "SendBrowseQuery", "SearchForFavorites", "SearchForItemKeys", "SendSearchQuery", "SendSellSearchQuery", "ReplicateItems",
            "RequestMoreBrowseResults", "RequestMoreItemSearchResults", "RequestMoreCommoditySearchResults",
            "RefreshItemSearchResults", "RefreshCommoditySearchResults",
        }, false)
        hookRequests({ "StartCommoditiesPurchase", "CancelCommoditiesPurchase", "ConfirmCommoditiesPurchase", "PlaceBid" }, true)
        if ChatFrameUtil and ChatFrameUtil.InsertLink then
            hooksecurefunc(ChatFrameUtil, "InsertLink", insertItemLink)
        elseif ChatEdit_InsertLink then
            hooksecurefunc(_G, "ChatEdit_InsertLink", insertItemLink)
        end
        self:UnregisterEvent("ADDON_LOADED")
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
        if value == Enum.PlayerInteractionType.Auctioneer then attachTab() end
    elseif event == "PLAYER_REGEN_ENABLED" then
        shortcutBound = nil
        updateBuyShortcut()
    elseif engine and event == "AUCTION_HOUSE_SHOW" then
        attachTab()
        if not engine:Open() then return end
        selected = nil
        resultList:ScrollToBegin(ScrollBoxConstants.NoScrollInterpolation)
        historyList:ScrollToBegin(ScrollBoxConstants.NoScrollInterpolation)
        render()
    elseif engine and event == "AUCTION_HOUSE_CLOSED" then
        engine:Close()
        panel:Hide()
    elseif event == "ITEM_DATA_LOAD_RESULT" then
        if panel:IsShown() then
            if value == inputItemID and itemInput:GetText() == inputItemText and inputItemText == tostring(value) then
                local name = itemName(value)
                if name then setItemInput(value, name) end
            end
            render()
        end
    elseif engine then
        engine:OnEvent(event, value, other)
    end
end)

SLASH_FOREVERBIDWATCH1 = "/fbw"
SlashCmdList.FOREVERBIDWATCH = function()
    if engine and engine.open and AuctionHouseFrame and AuctionHouseFrame:IsShown() then
        attachTab()
        if panel:IsShown() then
            AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
        else
            tabLibrary:SetSelected(addonName)
        end
    else
        print("포에버 경매장 구매 도우미: 먼저 경매장 NPC와 대화하세요.")
    end
end
