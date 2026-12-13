local _, addon = ...

local Auction = {}
Auction.__index = Auction
local MANUAL_REQUEST_INTERVAL = 0.65
local WATCH_REQUEST_INTERVAL = 0.8
local SEARCH_TIMEOUT = 8
local PURCHASE_TIMEOUT = 0.65
local COMMODITY_DETAILS_GRACE = 0.65
local WATCH_DISPLAY_LIFETIME = 1
local WATCH_RESULT_LIFETIME = 2

local function keyID(key)
    return table.concat({ key.itemID, key.itemLevel or 0, key.itemSuffix or 0, key.battlePetSpeciesID or 0 }, ":")
end

local function hasBuyout(row)
    return row and row.auctionID and row.buyoutAmount and row.buyoutAmount > 0
        and row.quantity and row.quantity > 0
end

local function buyoutEligible(row, cap)
    return hasBuyout(row) and row.buyoutAmount <= cap and not row.containsOwnerItem and not row.containsAccountItem
end

local function sellers(row, excludePlayer)
    local name, listed, playerListed = nil, 0, false
    for _, owner in ipairs(row.owners or {}) do
        if excludePlayer and owner == "player" then
            playerListed = true
        elseif owner ~= "" then
            name = name or (owner == "player" and (AUCTION_HOUSE_SELLER_YOU or "나") or owner)
            listed = listed + 1
        end
    end
    local total = row.totalNumberOfOwners or listed
    if excludePlayer and (playerListed or row.containsOwnerItem) then total = total - 1 end
    return name, math.max(listed, total)
end

local function sellerLabel(name, count)
    if name and count > 1 then return string.format("%s 외 %d명", name, count - 1) end
    if name then return name end
    if count > 0 then return string.format("%d명", count) end
end

local function cheaper(a, b)
    if a.price == b.price then return (a.auctionID or a.id) < (b.auctionID or b.id) end
    return a.price < b.price
end

local function commodityPurchaseKey(itemID)
    return "commodity:" .. itemID
end

local function purchaseKey(result)
    return result.commodity and commodityPurchaseKey(result.id) or result.auctionID
end

function addon.NewAuction(api, after, money, changed, sorts, now)
    return setmetatable({
        api = api, after = after, money = money, changed = changed, sorts = sorts or {}, now = now or GetTime,
        results = {}, quickResults = {}, pendingPurchases = {}, commodityRevision = 0, commoditySuccessOnly = {},
    }, Auction)
end

function Auction:Update(message)
    if message then self.message = message end
    if not self.deferUpdates then self.changed() end
end

function Auction:UpdatePurchase(message)
    self.purchaseNote = message
    self:Update(message)
end

function Auction:ClearPurchaseResults()
    self.quickResults = {}
    self:Update()
end

function Auction:Call(method, ...)
    local internal = self.internal
    self.internal = method
    local ok, err = pcall(self.api[method], ...)
    self.internal = internal
    if not ok then geterrorhandler()(err) end
    return ok
end

function Auction:CallFromClick(method, ...)
    local previous = self.internal
    local call = { method = method }
    self.internal = call
    self.after(0, function()
        if self.internal == call then self.internal = previous end
    end)
    -- Protected auction calls must inherit the hardware event from the button.
    self.api[method](...)
    self.internal = previous
end

function Auction:Open()
    if self.open then return false end
    self.open = true
    self:Update("구매 조건을 선택하고 감시를 시작하세요.")
    return true
end

function Auction:Close()
    local order = self.order
    self.open, self.scan, self.watch, self.partial, self.unanswered = nil, nil, nil, nil, nil
    self.results = {}
    self.purchaseNote = nil
    self.manualResults, self.batch = nil, nil
    if order and order.stage == "buying" then
        self:FinishOrder("경매장을 닫기 전에 구매 결과를 받지 못했습니다. 우편함을 확인하세요.")
        return
    end
    self.order = nil
    if order and order.result.commodity and order.stage == "quoted" then
        self:Call("CancelCommoditiesPurchase")
    end
    self:Update()
end

function Auction:FinishScan(message, partial)
    local scan = self.scan
    if not scan then return end
    self.scan = nil
    self.partial = partial
    table.sort(scan.results or self.results, cheaper)
    if scan.watched then
        local watch = self.watch
        if not partial and not scan.discardResults then
            self.results = scan.results
            self:RefreshWatchRows(watch)
            if not self.order then
                self:OfferCandidate()
                if not watch.candidate and watch.scope and watch.pending == 0 and watch.condition.keepWatching then
                    watch.scope, watch.remaining = nil, watch.condition.quantity
                end
            end
        end
        self:Scan({ watch.condition }, false, true)
        if self.order then
            message = self.message
        elseif partial then
            message = "전체 결과를 받지 못해 다시 조회합니다."
        elseif watch.candidate then
            message = "구매할 매물을 찾았습니다."
        elseif watch.remaining == 0 then
            message = "구매 목표 한도에 도달했습니다. 매물 감시 중입니다."
        else
            message = "상한가 이하 매물을 감시 중입니다."
        end
    end
    self:Update(message)
end

function Auction:AbortScan(message)
    local scan = self.scan
    if not scan then return end
    if scan.job and scan.job.sent then
        self.unanswered = scan.job
        if not scan.watched then
            message = message .. " 응답 대기가 계속되면 경매장을 다시 여세요."
        end
    end
    if scan.watched and self.watch then
        self.scan, self.partial = nil, true
        if not self.unanswered then self:Scan({ self.watch.condition }, false, true) end
        self:Update(message)
        return
    end
    scan.watched = nil
    self:FinishScan(message, true)
end

function Auction:Stop(keepOrder)
    local watch, batch = self.watch, self.batch
    local resumeWatch = self.order and self.order.resumeWatch
    local purchaseNote = self.purchaseNote
    if not self.order then self.purchaseNote = nil end
    self.watch = nil
    if self.order then self.order.resumeWatch = nil end
    if batch then self.batch, self.manualResults = nil, nil end
    if self.scan then
        self:AbortScan("조회를 중지했습니다.")
    elseif watch or batch or resumeWatch or (purchaseNote and not self.order) then
        self:Update("조회를 중지했습니다.")
    end
    if not keepOrder and self.order and self.order.stage ~= "buying" then
        self:Cancel()
    end
end

function Auction:Request(scan, job, method, ...)
    local args = { ... }
    local requestInterval = scan.watched and WATCH_REQUEST_INTERVAL or MANUAL_REQUEST_INTERVAL
    scan.job = job
    job.sent = false
    job.adding = method:match("^RequestMore") ~= nil
    job.watched = scan.watched
    job.request = {}
    local request = job.request
    local function current()
        return self.scan == scan and scan.job == job and job.request == request
    end
    local function timeout()
        if current() then
            if scan.watched then
                job.sent = false
            elseif job.snapshot then
                job.snapshot()
            end
            self:AbortScan("경매장 응답 시간이 초과됐습니다.")
        elseif job.watched and self.unanswered == job and job.request == request then
            self.unanswered = nil
            if self.watch then self:Scan({ self.watch.condition }, false, true) end
            self:Update("이전 조회의 응답 대기가 끝났습니다.")
        end
    end
    local function send()
        if not current() then return end
        local ready = self.api.IsThrottledMessageSystemReady()
        local now = self.now()
        local delay = ready and ((self.nextRequestAt or 0) - now) or requestInterval
        if delay > 0 then
            self.after(math.min(delay, requestInterval), send)
            return
        end
        job.sent = true
        self.nextRequestAt = now + requestInterval
        self.sendingSearch = job
        local sent = self:Call(method, unpack(args))
        self.sendingSearch = nil
        if not sent and current() then
            job.sent = false
            self:AbortScan("경매장 요청에 실패했습니다.")
            return
        end
        if scan.watched and current() then
            self.after(SEARCH_TIMEOUT, timeout)
            self:Update()
        end
    end
    if not scan.watched then self.after(SEARCH_TIMEOUT, timeout) end
    self.after(requestInterval, send)
end

function Auction:NextWatch(scan)
    scan.index = scan.index + 1
    local watch = scan.watches[scan.index]
    if not watch then
        local message = #scan.results > 0 and "검색 완료" or "상한가 이하 매물이 없습니다."
        self:FinishScan(message, scan.partial)
        return
    end
    scan.watch, scan.keys, scan.keyIndex = watch, {}, 0
    local commodityKey = scan.watched and self.watch.commodityKey
    if commodityKey then
        scan.keys[1] = commodityKey
        self:NextKey(scan)
        return
    end
    local job = { kind = "browse" }
    self:Request(scan, job, "SendBrowseQuery", self:BrowseQuery(watch.name))
end

function Auction:NextKey(scan)
    scan.keyIndex = scan.keyIndex + 1
    local key = scan.keys[scan.keyIndex]
    if not key then
        self:NextWatch(scan)
        return
    end
    self:Request(scan, { kind = "detail", key = key }, "SendSearchQuery", key, self.sorts, false)
end

function Auction:Scan(watches, missing, watched)
    if not self.open or self.scan or self.unanswered or (not watched and (self.watch or self.order)) then return false end
    local results = {}
    if not watched then self.results, self.batch, self.partial, self.manualRowsHidden = results, nil, nil, nil end
    self.manualResults = not watched
    if #watches == 0 then
        self.partial = missing
        self:Update(missing and "품목 정보를 불러오는 중입니다. 잠시 후 다시 조회하세요." or "관심 품목을 등록하세요.")
        return false
    end
    self.scan = { watches = watches, index = 0, partial = missing, seenAuctions = {}, watched = watched, results = results }
    self:NextWatch(self.scan)
    if not watched then self:Update("관심 품목 검색 중…") end
    return true
end

function Auction:CanStartWatch()
    return self.open == true and not (self.scan or self.order or self.watch)
        and (not self.unanswered or self.unanswered.watched == true)
end

function Auction:StartWatch(condition, message, remaining)
    if not condition or not self:CanStartWatch() then return false end
    self.watch = { condition = condition, remaining = remaining or condition.quantity, pending = 0, rows = {} }
    self.purchaseNote = nil
    self.results, self.batch, self.partial, self.manualRowsHidden = {}, nil, nil, nil
    if self.unanswered then
        message = message or "이전 조회가 끝나면 선택한 품목의 감시를 시작합니다."
    else
        self:Scan({ condition }, false, true)
    end
    self:Update(message or "선택한 품목을 감시 중입니다.")
    return true
end

function Auction:BrowseQuery(name)
    return { searchString = name, sorts = self.sorts, filters = {}, itemClassFilters = {} }
end

function Auction:FindItems(query, callback)
    if not self.open or self.watch or self.scan or self.order or self.unanswered then return false end
    self.scan = { foundItems = callback, query = query }
    local job = { kind = "browse" }
    if query then
        self:Request(self.scan, job, "SendBrowseQuery", self:BrowseQuery(query))
    else
        self:Request(self.scan, job, "SearchForFavorites", self.sorts)
    end
    self:Update(query and "아이템 이름을 검색 중입니다." or "경매장 즐겨찾기를 불러오는 중입니다.")
    return true
end

function Auction:BrowseResults(scan, job)
    local rows = self.api.GetBrowseResults()
    local full = self.api.HasFullBrowseResults()
    if not full and #rows > (job.pageSize or -1) then
        job.pageSize = #rows
        self:Request(scan, job, "RequestMoreBrowseResults")
        return
    end
    if not full then scan.partial = true end
    local seen = {}
    if scan.foundItems then
        local keys = {}
        for _, row in ipairs(rows) do
            local key = row.itemKey
            if (key.battlePetSpeciesID or 0) == 0 and not seen[key.itemID]
                and (scan.query or self.api.IsFavoriteItem(key)) then
                keys[#keys + 1], seen[key.itemID] = key, true
            end
        end
        self.scan = nil
        self:Update()
        scan.foundItems(keys)
        return
    end
    for _, row in ipairs(rows) do
        local key = row.itemKey
        if key.itemID == scan.watch.id and (key.battlePetSpeciesID or 0) == 0 then
            local signature = keyID(key)
            if not seen[signature] then
                seen[signature] = true
                scan.keys[#scan.keys + 1] = key
            end
        end
    end
    self:NextKey(scan)
end

function Auction:CommodityRows(id, cap)
    local rows, tiers, available = {}, {}, 0
    for index = 1, self.api.GetNumCommoditySearchResults(id) do
        local row = self.api.GetCommoditySearchResultInfo(id, index)
        if row and row.unitPrice > 0 and row.unitPrice <= cap and row.quantity > 0 then
            local owned = row.numOwnerItems or (row.containsOwnerItem and row.quantity or 0)
            local buyable = row.containsAccountItem and 0 or math.max(0, row.quantity - owned)
            rows[#rows + 1] = {
                id = id, unitPrice = row.unitPrice, quantity = row.quantity,
                price = row.unitPrice * row.quantity, available = buyable, buyable = buyable > 0,
            }
            if buyable > 0 then
                tiers[#tiers + 1] = {
                    unitPrice = row.unitPrice, quantity = buyable, index = index, searchRow = row,
                }
                available = available + buyable
            end
        end
    end
    table.sort(tiers, function(a, b)
        if a.unitPrice == b.unitPrice then return a.index < b.index end
        return a.unitPrice < b.unitPrice
    end)
    return rows, tiers, available
end

local function listingRows(results)
    local rows = {}
    for _, result in ipairs(results) do
        if result.commodity then
            for _, row in ipairs(result.rows) do rows[#rows + 1] = row end
        else
            rows[#rows + 1] = result
        end
    end
    return rows
end

function Auction:RefreshWatchRows(watch)
    local results, retained = self.results, watch.rows
    local rows = listingRows(results)
    if #rows == 0 then return end

    local displayUntil = self.now() + WATCH_DISPLAY_LIFETIME
    local occurrences = {}
    local hasNewResult = false
    for _, row in ipairs(rows) do
        local key
        if row.auctionID then
            key = table.concat({ "item", row.auctionID, row.price }, ":")
        else
            -- The server can return separate stacks with the same unit price.
            local group = not row.buyable and "owned" or row.available < row.quantity and "mixed" or "available"
            local priceGroup = table.concat({ "commodity", row.id, row.unitPrice, group }, ":")
            occurrences[priceGroup] = (occurrences[priceGroup] or 0) + 1
            key = priceGroup .. ":" .. occurrences[priceGroup]
        end
        if not retained[key] then hasNewResult = true end
        retained[key] = { row = row, displayUntil = displayUntil }
    end
    if hasNewResult then
        PlaySoundFile("Interface\\AddOns\\ForeverBidWatch\\CashRegister.ogg")
    end
    self.after(WATCH_DISPLAY_LIFETIME, function()
        if self.watch ~= watch or watch.rows ~= retained then return end
        for _, entry in pairs(retained) do
            if entry.displayUntil == displayUntil then
                self:Update()
                return
            end
        end
    end)
    -- Keep offers and repeated-listing detection through the existing refresh window.
    self.after(WATCH_RESULT_LIFETIME, function()
        if self.watch ~= watch or watch.rows ~= retained then return end
        for key, entry in pairs(retained) do
            if entry.displayUntil <= displayUntil then retained[key] = nil end
        end
        if self.results == results then
            self.results, watch.candidate = {}, nil
            self:Update()
        end
    end)
end

function Auction:VisibleResults()
    local rows = {}
    if self.watch then
        local now = self.now()
        for _, entry in pairs(self.watch.rows) do
            if entry.displayUntil > now then rows[#rows + 1] = entry.row end
        end
    elseif not self.manualRowsHidden then
        rows = listingRows(self.results)
    end
    table.sort(rows, function(a, b)
        if a.unitPrice ~= b.unitPrice then return a.unitPrice < b.unitPrice end
        if a.price == b.price and a.quantity ~= b.quantity then return a.quantity < b.quantity end
        return cheaper(a, b)
    end)
    return rows
end

function Auction:DetailResults(scan, job, commodity)
    local api, watch, key = self.api, scan.watch, job.key
    local full, count, nextPage, argument
    if commodity then
        argument, nextPage = watch.id, "RequestMoreCommoditySearchResults"
        full = api.HasFullCommoditySearchResults(argument)
        count = api.GetNumCommoditySearchResults(argument)
    else
        argument, nextPage = key, "RequestMoreItemSearchResults"
        full = api.HasFullItemSearchResults(argument)
        count = api.GetNumItemSearchResults(argument)
    end
    job.snapshot = function()
        if commodity then
            local rows, tiers, available = self:CommodityRows(watch.id, watch.cap)
            if #rows > 0 then
                local lowest = (tiers[1] or rows[1]).unitPrice
                local result = {
                    commodity = true, id = watch.id, name = watch.name, cap = watch.cap,
                    rows = rows, tiers = tiers, available = available, unitPrice = lowest, price = lowest,
                    buyable = available > 0,
                }
                for _, row in ipairs(rows) do row.name, row.listing = result.name, result end
                scan.results[#scan.results + 1] = result
            end
        else
            for index = 1, api.GetNumItemSearchResults(key) do
                local row = api.GetItemSearchResultInfo(key, index)
                if hasBuyout(row) and row.buyoutAmount <= watch.cap * row.quantity and not scan.seenAuctions[row.auctionID] then
                    scan.seenAuctions[row.auctionID] = true
                    scan.results[#scan.results + 1] = {
                        id = watch.id, key = key, name = watch.name, cap = watch.cap, link = row.itemLink,
                        auctionID = row.auctionID, quantity = row.quantity, price = row.buyoutAmount,
                        unitPrice = row.buyoutAmount / row.quantity,
                        buyable = buyoutEligible(row, watch.cap), searchRow = row,
                    }
                end
            end
        end
    end
    if not full and count > (job.pageSize or -1) then
        job.pageSize = count
        self:Request(scan, job, nextPage, argument)
        return
    end
    if not full then scan.partial = true end
    job.snapshot()
    if commodity then
        if scan.watched and full then self.watch.commodityKey = key end
        scan.keyIndex = #scan.keys
    end
    self:NextKey(scan)
end

function Auction:ExternalQuery(commodityAction, method)
    if self.internal then return end
    if commodityAction and (not method or method == "ConfirmCommoditiesPurchase") then
        self.commodityRevision = self.commodityRevision + 1
    end
    if not self.open then return end
    local batch = self.batch
    if batch then self.batch, self.manualResults = nil, nil end
    if self.scan and (not commodityAction or not self.scan.watched) then
        self:AbortScan("다른 경매장 작업으로 조회를 중지했습니다.")
    end
    if not self.order then
        if batch then self:Update("다른 경매장 작업으로 전체 구매를 중지했습니다.") end
        return
    end
    self.order.resumeWatch = nil
    if self.order.stage == "buying" then
        if commodityAction then self:FinishOrder("다른 거래가 시작되어 구매 결과를 확인할 수 없습니다.", true) end
        return
    end
    if commodityAction then
        -- Another caller now owns the global quote. Do not cancel its request.
        self:FinishOrder("다른 경매장 작업으로 구매 확인을 종료했습니다.", false)
    elseif self.order.stage == "waiting" then
        self.order.stage = "discard"
        self:UpdatePurchase("대기 중인 견적을 취소합니다…")
    else
        self:Cancel()
    end
end

function Auction:ApplyWatchPurchase(watch, order, confirmed)
    watch.remaining = watch.remaining - confirmed
    if type(watch.scope) == "table" then watch.scope[order.result.auctionID] = nil end
    if watch.remaining ~= 0 then return false end
    if watch.condition.keepWatching then
        watch.scope, watch.remaining = nil, watch.condition.quantity
    end
    return true
end

local function purchaseSeller(order, quantity)
    local result = order.result
    if not result.commodity then return sellerLabel(sellers(result.searchRow)) end
    if order.priceChanged or order.total ~= order.estimate then return end
    local quantities, count, lead = {}, 0, nil
    for _, tier in ipairs(result.tiers) do
        local owner, ownerCount = sellers(tier.searchRow, true)
        if not owner or ownerCount ~= 1 then
            -- A grouped row lists owners without their individual quantities.
            if count == 0 and quantity == tier.quantity then return sellerLabel(owner, ownerCount) end
            return
        end
        local take = math.min(tier.quantity, quantity)
        if not quantities[owner] then count = count + 1 end
        quantities[owner] = (quantities[owner] or 0) + take
        if not lead or quantities[owner] > quantities[lead]
            or (quantities[owner] == quantities[lead] and owner < lead) then
            lead = owner
        end
        quantity = quantity - take
        if quantity == 0 then return sellerLabel(lead, count) end
    end
end

function Auction:FinishOrder(message, invalidate, outcome, confirmed, reason)
    local order = self.order
    if not order then return end
    self.order = nil
    self.purchaseNote = order.stage ~= "buying" and outcome == "실패" and message or nil
    local quantityUnknown = order.commoditySucceeded and not outcome
    if quantityUnknown then
        self.commoditySuccessOnly[order.result.id] = true
        message, outcome, confirmed, reason = "구매 완료. 실제 수량은 우편함을 확인하세요.", "완료", order.quantity, "수량 미확인"
    elseif order.stage == "buying" and not outcome then
        outcome = "확인 필요"
        self.pendingPurchases[purchaseKey(order.result)] = order
    end
    if outcome and order.stage == "buying" then
        local result = order.result
        local quantity = not quantityUnknown and confirmed or nil
        local total = quantity == order.quantity and not order.priceChanged and order.total or nil
        local requestedTotal = order.direct and order.estimate or order.total
        local receipt = {
            id = result.id, name = result.name, link = result.link, quantity = quantity,
            total = total, status = outcome, message = message, reason = reason,
            seller = purchaseSeller(order, quantity or order.quantity), sellerEstimated = result.commodity,
            requestedUnitPrice = math.ceil(requestedTotal / order.quantity),
            requestedQuantity = order.quantity, requestedTotal = requestedTotal,
        }
        order.receipt = receipt
        table.insert(self.quickResults, 1, receipt)
    end
    local watch = order.watch
    if invalidate and (not watch or self.watch ~= watch) then
        for index = #self.results, 1, -1 do
            if self.results[index] == order.result then table.remove(self.results, index) end
        end
    end
    local reserved = outcome == "확인 필요" and order.quantity or confirmed
    if reserved and order.batch and self.batch == order.batch and order.limit then
        local remaining = order.batch.remaining
        local id = order.result.id
        remaining[id] = (remaining[id] or order.limit) - reserved
    end
    if watch and self.watch == watch then
        watch.candidate = nil
        if outcome == "실패" then
            -- Replacing the scan invalidates its callbacks. Request schedules the next watch interval.
            self.scan, self.unanswered, self.partial = nil, nil, nil
            self:Scan({ watch.condition }, false, true)
        elseif outcome == "확인 필요" then
            watch.pending = watch.pending + order.quantity
        elseif confirmed and self:ApplyWatchPurchase(watch, order, confirmed) and not quantityUnknown then
            message = "목표 수량을 구매했습니다. 매물 감시 중입니다."
        end
    elseif order.resumeWatch and (outcome == "완료" or outcome == "실패")
        and (not order.batch or (self.batch == order.batch and not self:GetBatchCandidate(order.batch.conditions))) then
        local remaining = order.limit
        if order.batch then
            remaining = order.batch.remaining[order.result.id] or remaining
        elseif remaining and confirmed then
            remaining = remaining - confirmed
        end
        if remaining == 0 then remaining = nil end
        if self:StartWatch(order.resumeWatch, message .. " 다음 매물을 감시합니다.", remaining) then return end
    end
    self:Update(message)
end

local function estimate(tiers, quantity, budget)
    local total, remaining = 0, quantity
    for _, tier in ipairs(tiers) do
        local wanted = math.min(tier.quantity, remaining)
        local take = math.min(wanted, math.floor((budget - total) / tier.unitPrice))
        remaining = remaining - take
        total = total + take * tier.unitPrice
        if remaining == 0 or take < wanted then break end
    end
    return total, quantity - remaining
end

function Auction:MaxCommodityQuantity(listing, limit)
    local _, quantity = estimate(listing.tiers, limit, listing.cap)
    return quantity
end

function Auction:OfferFor(result, condition, remaining, scope)
    if remaining == 0 or not result.buyable then return end
    if result.commodity and (not scope or scope == true) then
        local wanted = math.min(remaining or result.available, result.available)
        local total, quantity = estimate(result.tiers, wanted, self.money())
        if quantity == 0 then return end
        return { result = result, condition = condition, quantity = quantity, total = total, limit = remaining,
            unitPrice = math.ceil(total / quantity) }
    elseif not result.commodity and (not remaining or result.quantity <= remaining)
        and (not scope or type(scope) == "table" and scope[result.auctionID]) then
        return { result = result, condition = condition, quantity = result.quantity, total = result.price, limit = remaining }
    end
end

function Auction:FindCandidate(condition, remaining, scope, listing, attempted)
    for _, result in ipairs(self.results) do
        if (not listing or listing == result) and not self:IsPurchasePending(result) and (not attempted or not attempted[result])
            and result.id == condition.id and result.cap == condition.cap then
            local candidate = self:OfferFor(result, condition, remaining, scope)
            if candidate then return candidate end
        end
    end
end

function Auction:IsPurchasePending(result)
    return self.pendingPurchases[purchaseKey(result)] ~= nil
end

function Auction:FindWatchCandidate(watch, listing)
    local remaining = watch.remaining and math.max(0, watch.remaining - watch.pending)
    return self:FindCandidate(watch.condition, remaining, watch.scope, listing)
end

function Auction:OfferCandidate()
    local watch = self.watch
    if not watch.scope and not watch.condition.quantity then
        local remaining, scope = 0, {}
        for _, result in ipairs(self.results) do
            if result.commodity then
                remaining, scope = result.available, true
                break
            elseif result.buyable then
                remaining = remaining + result.quantity
                scope[result.auctionID] = true
            end
        end
        if remaining > 0 then watch.remaining, watch.scope = remaining, scope end
    end
    watch.candidate = self:FindWatchCandidate(watch)
end

function Auction:CanBuy()
    return self.open and not (self.order or self.unanswered or (self.scan and not self.scan.watched))
end

function Auction:GetCandidate(condition, listing)
    if not self:CanBuy() then return end
    local watch = self.watch
    if watch then
        if not listing or not watch.candidate or listing == watch.candidate.result then return watch.candidate end
        return self:FindWatchCandidate(watch, listing)
    end
    if condition and self.manualResults and not self.partial then
        local batch = self.batch
        local limit = batch and batch.remaining[condition.id] or condition.quantity
        return self:FindCandidate(condition, limit, nil, listing, batch and batch.attempted)
    end
end

function Auction:GetBatchCandidate(conditions)
    if not self:CanBuy() then return end
    if self.watch then return self.watch.candidate end
    if not self.manualResults or self.partial then return end

    local byID, batch = {}, self.batch
    for _, condition in ipairs(conditions) do byID[condition.id] = condition end
    for _, result in ipairs(self.results) do
        local condition = byID[result.id]
        if condition and condition.cap == result.cap and not self:IsPurchasePending(result)
            and (not batch or not batch.attempted[result]) then
            local limit = batch and batch.remaining[result.id] or condition.quantity
            local candidate = self:OfferFor(result, condition, limit)
            if candidate then return candidate end
        end
    end
end

function Auction:BuyAll(conditions)
    local candidate = self:GetBatchCandidate(conditions)
    if not candidate then return false end
    if not self.watch and not self.batch then
        self.batch = { conditions = conditions, remaining = {}, attempted = {} }
    end
    return self:BuyOffer(candidate)
end

function Auction:BuyCandidate(condition, listing)
    return self:BuyOffer(self:GetCandidate(condition, listing))
end

function Auction:BuyOffer(candidate)
    if not candidate then return false end
    if self.watch then self.watch.candidate = candidate end
    if not self:Prepare(candidate.result, candidate.quantity, candidate) then return false end
    if candidate.result.commodity then return true end
    return self:Confirm()
end

function Auction:BeginInstantPurchase()
    if not self.deferUpdates then
        self.deferUpdates = true
        self.after(0, function()
            self.deferUpdates = nil
            self:Update()
        end)
    end
    local watch = self.watch
    if not watch then
        self.manualRowsHidden = true
        return
    end
    self.results = {}
    watch.rows, watch.candidate = {}, nil
    local scan = self.scan
    local job = scan and scan.job
    if not job or job.kind ~= "detail" then return end
    if job.sent then
        scan.discardResults = true
    elseif job.adding or scan.keyIndex > 1 then
        self.scan = nil
        self:Scan({ watch.condition }, false, true)
    end
end

function Auction:Prepare(result, quantity, candidate)
    if not self.open or self.order or (self.scan and not self.scan.watched) or not result or not result.buyable then return false end
    if self:IsPurchasePending(result) then
        self:UpdatePurchase("이전 구매 결과를 확인하려면 우편함을 확인하세요.")
        return false
    end
    if self.watch and (not candidate or candidate ~= self.watch.candidate) then return false end
    local found = false
    for _, row in ipairs(self.results) do
        if row == result then
            found = true
            break
        end
    end
    if not found then return false end
    if not self.api.IsThrottledMessageSystemReady() then
        self:UpdatePurchase("경매장이 처리 중입니다. 잠시 후 다시 눌러 주세요.")
        return false
    end
    local direct = candidate ~= nil
    local order = { result = result, stage = "quoted", quantity = result.quantity, total = result.price,
        direct = direct, watch = self.watch }
    if direct and not order.watch then
        local condition = candidate.condition
        order.resumeWatch = { id = result.id, name = result.name, cap = condition.cap,
            quantity = condition.quantity, keepWatching = condition.keepWatching }
        order.limit = candidate.limit
    end
    if result.commodity then
        if not quantity or quantity < 1 or quantity > result.available or quantity % 1 ~= 0 then
            self:UpdatePurchase("구매 가능 범위에서 수량을 입력하세요.")
            return false
        end
        order.stage, order.quantity, order.total = "waiting", quantity, nil
        if direct then
            order.estimate, order.maxUnit = candidate.total, candidate.unitPrice
        else
            local total, affordable = estimate(result.tiers, quantity, result.cap)
            if affordable < quantity then
                self:UpdatePurchase("즉시구매 총액이 상한가를 초과합니다.")
                return false
            end
            order.estimate = total
        end
    end
    if direct and self.batch then
        order.batch = self.batch
        self.batch.attempted[result] = true
    end
    if (order.estimate or order.total) > self.money() then
        if direct then
            self.order = order
            self:FinishOrder("소지한 골드가 부족합니다.", false, "실패", nil, "잔액 부족")
            return false
        end
        self:UpdatePurchase("소지한 골드가 부족합니다.")
        return false
    end
    self.order = order
    if result.commodity then
        if direct then self:BeginInstantPurchase() end
        self.after(PURCHASE_TIMEOUT, function()
            if self.order == order and (order.stage == "waiting" or order.stage == "discard") then
                self:CancelQuote("견적 응답이 지연됐습니다.", true, "실패", "견적 응답 없음")
            end
        end)
        -- The native buy frame also supplies the unit price displayed to the player.
        local roundUnitPrice = AuctionHouseUtil and AuctionHouseUtil.SanitizeAuctionHousePrice or math.ceil
        self:CallFromClick("StartCommoditiesPurchase", result.id, quantity, roundUnitPrice(order.estimate / quantity))
        if self.order == order and order.stage == "waiting" then self:UpdatePurchase("서버 견적을 기다리는 중…") end
    elseif not direct then
        self:UpdatePurchase("매물과 총액을 확인한 뒤 구매를 확정하세요.")
    end
    return true
end

function Auction:CancelQuote(message, invalidate, outcome, reason)
    self:FinishOrder(message, invalidate, outcome, nil, reason)
    if self.open then self:Call("CancelCommoditiesPurchase") end
end

function Auction:Cancel()
    local order = self.order
    if not order or order.stage == "buying" or order.stage == "discard" then return end
    if order.stage == "waiting" then
        order.stage = "discard"
        self:UpdatePurchase("대기 중인 견적을 취소합니다…")
    elseif order.result.commodity then
        self:CancelQuote("구매를 취소했습니다.")
    else
        self:FinishOrder("구매를 취소했습니다.")
    end
end

function Auction:Quote(unitPrice, total)
    local order = self.order
    if not order or not order.result.commodity then return end
    if order.stage == "discard" then
        self:CancelQuote("구매를 취소했습니다.")
    elseif order.stage == "buying" then
        if total and (total ~= order.total or unitPrice > (order.maxUnit or order.result.cap)) then
            order.priceChanged = true
            self:Update("구매 요청 후 가격이 바뀌어 서버 응답을 기다리는 중입니다.")
        end
    elseif order.stage == "waiting" or order.stage == "quoted" then
        local duration = self.api.GetQuoteDurationRemaining()
        if duration <= 0 then
            self:CancelQuote("견적이 만료됐습니다.", true, "실패", "견적 만료")
            return
        end
        if not total or total <= 0 or total > order.estimate or not unitPrice or unitPrice <= 0
            or unitPrice > (order.maxUnit or order.result.cap) or (order.total and order.total ~= total) then
            self:CancelQuote("가격 또는 구매 가능 수량이 바뀌었습니다.", true, "실패", "가격·수량 변경")
            return
        end
        if order.stage == "quoted" then return end
        order.stage, order.total = "quoted", total
        if order.direct then
            self:Confirm()
            return
        end
        self:UpdatePurchase("서버 견적을 확인한 뒤 구매를 확정하세요.")
        self.after(duration, function()
            if self.order == order and order.stage == "quoted" then
                self:CancelQuote("견적이 만료됐습니다. 다시 조회하세요.", true)
            end
        end)
    end
end

function Auction:Confirm()
    local order = self.order
    if not self.open or not order or order.stage ~= "quoted" then return false end
    local result, api = order.result, self.api
    if result.commodity then
        if api.GetQuoteDurationRemaining() <= 0 then
            self:CancelQuote("견적이 만료됐습니다.", true, "실패", "견적 만료")
            return false
        end
    else
        local latest
        for index = 1, api.GetNumItemSearchResults(result.key) do
            local row = api.GetItemSearchResultInfo(result.key, index)
            if row and row.auctionID == result.auctionID then
                latest = row
                break
            end
        end
        if not buyoutEligible(latest, result.cap) or latest.buyoutAmount ~= result.price
            or latest.quantity ~= result.quantity then
            self:FinishOrder("가격이나 수량이 바뀌었거나 매물이 이미 판매됐습니다.", true, "실패", nil, "매물 변경")
            return false
        end
    end
    if order.total > self.money() then
        if order.direct then
            if result.commodity then
                self:CancelQuote("소지한 골드가 부족합니다.", false, "실패", "잔액 부족")
            else
                self:FinishOrder("소지한 골드가 부족합니다.", false, "실패", nil, "잔액 부족")
            end
            return false
        end
        self:UpdatePurchase("소지한 골드가 부족합니다.")
        return false
    end
    -- The commodity confirmation consumes the quote from the click that already passed the throttle check.
    if not (order.direct and result.commodity) and not api.IsThrottledMessageSystemReady() then
        if order.direct then self:FinishOrder("경매장이 처리 중입니다. 다시 시도하세요.", false, "실패") end
        self:UpdatePurchase("경매장이 처리 중입니다. 잠시 후 다시 눌러 주세요.")
        return false
    end
    order.stage = "buying"
    self.purchaseNote = nil
    order.commodityRevision = self.commodityRevision
    self.after(PURCHASE_TIMEOUT, function()
        if self.order == order and not order.commoditySucceeded then
            local message = order.priceChanged and "구매 요청 후 가격이 바뀌어 결과를 확인하지 못했습니다."
                or "구매 응답을 확인하지 못했습니다."
            self:FinishOrder(message .. " 우편함을 확인하세요.", true)
        end
    end)
    if result.commodity then
        if not self:Call("ConfirmCommoditiesPurchase", result.id, order.quantity) then
            self:FinishOrder("구매 요청에 실패했습니다. 다시 조회하세요.", true, "실패")
            return false
        end
    else
        if order.direct then self:BeginInstantPurchase() end
        self:CallFromClick("PlaceBid", result.auctionID, result.price)
    end
    if self.order == order then self:Update("구매 결과를 기다리는 중…") end
    return true
end

local function searchResponse(job, event, value)
    if job.kind == "browse" then
        if event == "AUCTION_HOUSE_BROWSE_FAILURE" then return "failure" end
        if event == (job.adding and "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" or "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") then
            return "browse"
        end
    elseif event == (job.adding and "COMMODITY_SEARCH_RESULTS_ADDED" or "COMMODITY_SEARCH_RESULTS_UPDATED")
        and value == job.key.itemID then
        return "commodity"
    elseif event == (job.adding and "ITEM_SEARCH_RESULTS_ADDED" or "ITEM_SEARCH_RESULTS_UPDATED")
        and value and keyID(value) == keyID(job.key) then
        return "item"
    end
end

local function purchasedQuantity(order, event, value, quantity)
    if not order.result.commodity and event == "AUCTION_HOUSE_PURCHASE_COMPLETED" and value == order.result.auctionID then
        return order.quantity
    elseif order.result.commodity and event == "COMMODITY_PURCHASED" and value == order.result.id
        and type(quantity) == "number" and quantity > 0 and quantity <= order.quantity and quantity % 1 == 0 then
        return quantity
    end
end

local function purchaseError(value)
    local errors = Enum and Enum.AuctionHouseError
    if errors and value then
        if value == errors.NotEnoughMoney then return "소지한 골드가 부족합니다.", "잔액 부족" end
        if value == errors.ItemNotFound then return "매물이 이미 판매됐습니다.", "매물 변경" end
    end
    local message = value and AuctionHouseUtil and AuctionHouseUtil.GetErrorText(value)
    return message and message ~= "" and message or "경매장이 구매를 거절했습니다."
end

function Auction:FinishPendingPurchase(key, pending, quantity)
    local receipt = pending.receipt
    receipt.quantity, receipt.status, receipt.message = quantity, "완료", "지연된 구매 완료 응답을 받았습니다."
    receipt.seller = purchaseSeller(pending, quantity or pending.quantity)
    if not quantity then
        self.commoditySuccessOnly[receipt.id] = true
        receipt.reason = "수량 미확인"
    end
    receipt.total = quantity == pending.quantity and not pending.priceChanged and pending.total or nil
    local accounted = quantity or pending.quantity
    self.pendingPurchases[key] = nil
    if pending.batch and self.batch == pending.batch and pending.limit then
        local remaining = pending.batch.remaining
        remaining[receipt.id] = remaining[receipt.id] + pending.quantity - accounted
    end
    local watch = pending.watch
    if watch and self.watch == watch then
        watch.pending = watch.pending - pending.quantity
        self:ApplyWatchPurchase(watch, pending, accounted)
        watch.candidate = nil
    end
    self:Update(not self.order and receipt.message or nil)
end

function Auction:CommoditySucceeded()
    local active = self.order
    local order = active and active.stage == "buying" and active.result.commodity and active or nil
    local pendingKey
    for key, pending in pairs(self.pendingPurchases) do
        if pending.result.commodity then
            if order then return end
            order, pendingKey = pending, key
        end
    end
    if not order or order.commodityRevision ~= self.commodityRevision or order.commoditySucceeded then return end
    if pendingKey then
        self:FinishPendingPurchase(pendingKey, order)
        return
    end
    order.commoditySucceeded = true
    -- Give the quantity-bearing event time to arrive before accounting for the full requested quantity.
    self.after(COMMODITY_DETAILS_GRACE, function()
        if self.order == order then self:FinishOrder("구매 완료", true) end
    end)
end

function Auction:OnEvent(event, value, other)
    if event == "COMMODITY_PURCHASE_SUCCEEDED" then
        self:CommoditySucceeded()
        return
    end
    -- Once a quantity-free success was used, a later quantity event for the same item could belong to it.
    if event == "COMMODITY_PURCHASED" and value and self.commoditySuccessOnly[value] then return end
    local key = event == "AUCTION_HOUSE_PURCHASE_COMPLETED" and value
        or (event == "COMMODITY_PURCHASED" and value and commodityPurchaseKey(value))
    local pending = key and self.pendingPurchases[key]
    -- A commodity result can only be matched if no external confirmation has intervened.
    local lateQuantity = pending and (not pending.result.commodity or pending.commodityRevision == self.commodityRevision)
        and purchasedQuantity(pending, event, value, other)
    if lateQuantity then
        self:FinishPendingPurchase(key, pending, lateQuantity)
        return
    end
    if self.unanswered and searchResponse(self.unanswered, event, value) then
        self.unanswered = nil
        if self.watch then self:Scan({ self.watch.condition }, false, true) end
        self:Update("이전 조회가 끝났습니다.")
        return
    end
    local scan = self.scan
    local job = scan and scan.job
    if job and job.sent then
        if event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" and self.sendingSearch == job then
            job.sent = false
            self:AbortScan("경매장이 조회를 처리하지 못했습니다.")
            return
        end
        local response = searchResponse(job, event, value)
        if response then
            job.sent = false
            if scan.discardResults then
                self:FinishScan()
            elseif response == "browse" then
                self:BrowseResults(scan, job)
            elseif response == "failure" then
                self:AbortScan("경매장이 조회를 거절했습니다.")
            else
                self:DetailResults(scan, job, response == "commodity")
            end
            if self.scan == scan and scan.watched then self:Update() end
        end
    end

    local order = self.order
    if not order then return end
    if event == "COMMODITY_PRICE_UPDATED" then
        self:Quote(value, other)
    elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        local method = type(self.internal) == "table" and self.internal.method or self.internal
        if order.stage == "waiting" and method == "StartCommoditiesPurchase" then
            self:FinishOrder("경매장이 견적 요청을 처리하지 못했습니다.", true, "실패", nil, "견적 요청 거절")
        elseif order.stage == "buying" then
            local message = "경매장이 구매 요청을 처리하지 못했습니다. 다시 눌러 주세요."
            if method == "ConfirmCommoditiesPurchase" then
                self:CancelQuote(message, true, "실패", "구매 요청 거절")
            elseif method == "PlaceBid" then
                self:FinishOrder(message, true, "실패", nil, "구매 요청 거절")
            end
        end
    elseif event == "COMMODITY_PRICE_UNAVAILABLE" and order.result.commodity and order.stage ~= "buying" then
        if order.stage == "discard" then
            self:FinishOrder("구매를 취소했습니다.")
        else
            self:FinishOrder("서버가 견적을 제공하지 못했습니다.", true, "실패", nil, "견적 불가")
        end
    elseif order.stage == "buying" then
        local quantity = purchasedQuantity(order, event, value, other)
        if quantity then
            self:FinishOrder("구매 완료", true, "완료", quantity)
        elseif (event == "AUCTION_HOUSE_SHOW_ERROR" and not self.sendingSearch)
            or (event == "COMMODITY_PURCHASE_FAILED" and order.result.commodity) then
            local message, reason = purchaseError(value)
            self:FinishOrder(message, true, "실패", nil, reason)
        end
    end
end
