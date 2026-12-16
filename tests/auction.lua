local addon = {}
assert(loadfile("ForeverBidWatch/Debug.lua"))("ForeverBidWatch", addon)
assert(loadfile("ForeverBidWatch/Auction.lua"))("ForeverBidWatch", addon)

local sounds
function PlaySoundFile(path) sounds[#sounds + 1] = path end

local function setup()
    sounds = {}
    local env = { now = 0, timers = {}, calls = {}, ready = true, money = 10000, duration = 4 }
    local api = {}
    for _, name in ipairs({
        "SendBrowseQuery", "SendSearchQuery", "StartCommoditiesPurchase",
        "ConfirmCommoditiesPurchase", "CancelCommoditiesPurchase", "PlaceBid",
        "RequestMoreBrowseResults", "RequestMoreCommoditySearchResults", "RequestMoreItemSearchResults", "SearchForFavorites",
    }) do
        api[name] = function(...)
            if name == "SendBrowseQuery" then
                local query = ...
                assert(type(query.filters) == "table" and type(query.itemClassFilters) == "table")
            end
            local call = { name, ... }
            call.at = env.now
            env.calls[#env.calls + 1] = call
            if env.onCall then env.onCall(name) end
        end
    end
    function api.IsThrottledMessageSystemReady()
        env.checks = (env.checks or 0) + 1
        return env.ready
    end
    function api.IsFavoriteItem(key) return key.itemID == 1 end
    function api.GetBrowseResults() return env.browse or {} end
    function api.HasFullBrowseResults() return not env.partial end
    function api.HasFullCommoditySearchResults() return not env.partial end
    function api.HasFullItemSearchResults() return not env.partial end
    function api.GetNumCommoditySearchResults() return #(env.commodities or {}) end
    function api.GetCommoditySearchResultInfo(_, index) return env.commodities[index] end
    function api.GetNumItemSearchResults(key) return #(env.items[key.itemLevel] or {}) end
    function api.GetItemSearchResultInfo(key, index) return env.items[key.itemLevel][index] end
    function api.GetQuoteDurationRemaining() return env.duration end

    local function after(delay, callback)
        env.timers[#env.timers + 1] = { at = env.now + delay, callback = callback }
    end

    function env:advance(delay)
        local deadline = self.now + delay
        while true do
            table.sort(self.timers, function(a, b) return a.at < b.at end)
            local timer = self.timers[1]
            if not timer or timer.at > deadline then break end
            table.remove(self.timers, 1)
            self.now = timer.at
            timer.callback()
        end
        self.now = deadline
    end

    function env:count(name)
        local count = 0
        for _, call in ipairs(self.calls) do
            if call[1] == name then count = count + 1 end
        end
        return count
    end

    env.engine = addon.NewAuction(api, after, function() return env.money end, function() end,
        nil, function() return env.now end)
    env.engine:Open()
    return env
end

local function commoditySearch(env, listings)
    local key = { itemID = 1, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
    env.browse = { { itemKey = key } }
    env.commodities = listings or {
        { unitPrice = 661, quantity = 100, numOwnerItems = 0 },
        { unitPrice = 80, quantity = 3, numOwnerItems = 1 },
        { unitPrice = 100, quantity = 5, numOwnerItems = 0 },
        { unitPrice = 10, quantity = 4, containsAccountItem = true, numOwnerItems = 0 },
    }
    assert(env.engine:Scan({ { id = 1, name = "Ore", cap = 660 } }))
    env:advance(1)
    env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    env:advance(1)
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 99)
    assert(env.engine.scan)
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(not env.engine.scan)
    return env.engine.results[1]
end

do
    local env = setup()
    local ownerReads = 0
    local firstRow = setmetatable({ unitPrice = 10, quantity = 2, totalNumberOfOwners = 1 }, {
        __index = function(_, key)
            if key == "owners" then
                ownerReads = ownerReads + 1
                return { "Rae" }
            end
        end,
    })
    local result = commoditySearch(env, {
        firstRow,
        { unitPrice = 20, quantity = 4, owners = { "Bo" }, totalNumberOfOwners = 1 },
        { unitPrice = 30, quantity = 3, owners = { "Rae" }, totalNumberOfOwners = 1 },
        { unitPrice = 40, quantity = 2, owners = { "Ceci" }, totalNumberOfOwners = 1 },
        { unitPrice = 50, quantity = 10, owners = { "Dee" }, totalNumberOfOwners = 1 },
    })
    assert(env.engine:Prepare(result, 10))
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 23, 230)
    assert(env.engine:Confirm())
    assert(ownerReads == 0, "Search and purchase submission must defer reading seller names")
    env:advance(8.1)
    local receipt = env.engine.quickResults[1]
    assert(receipt.seller == "Rae 외 2명", "The seller with the largest combined quantity leads the estimate")
    env.engine:OnEvent("COMMODITY_PURCHASED", result.id, 9)
    assert(receipt.seller == "Rae 외 1명", "A late partial fill updates the seller estimate")
end

do
    local env = setup()
    local condition = { id = 1, name = "Ore", cap = 100 }
    env.browse = { { itemKey = { itemID = 1 } } }
    env.commodities = {
        { unitPrice = 20, quantity = 11 },
        { unitPrice = 100, quantity = 2 },
        { unitPrice = 101, quantity = 1 },
    }
    assert(env.engine:Scan({ condition }))
    env:advance(1)
    env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    env:advance(1)
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    local result = env.engine.results[1]
    local matches = env.engine:VisibleResults()
    assert(#sounds == 0, "Manual searches must be silent")
    assert(#matches == 2 and matches[1].price == 220 and matches[2].price == 200, "Search results must be sorted by unit price")
    assert(result.available == 13 and result.unitPrice == 20)
    assert(not env.engine:Prepare(result, 6) and env:count("StartCommoditiesPurchase") == 0)
    assert(env.engine:BuyAll({ condition }))
    assert(#env.engine:VisibleResults() == 0, "Instant buy must also clear the results of a manual search")
    assert(env.engine.order.quantity == 13 and env.engine.order.estimate == 420)
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 33, 421)
    assert(env:count("CancelCommoditiesPurchase") == 1 and env:count("ConfirmCommoditiesPurchase") == 0)
end

do
    local env = setup()
    local result = commoditySearch(env)
    assert(result.available == 7 and result.unitPrice == 80)
    assert(not env.engine:Prepare(result, 8))
    assert(env.engine:Prepare(result, 4))
    assert(env.engine.order.estimate == 360)
    assert(env:count("StartCommoditiesPurchase") == 1)
    assert(not env.engine:Confirm())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 90, 360)
    assert(env:count("ConfirmCommoditiesPurchase") == 0)
    assert(env.engine:Confirm())
    assert(not env.engine:Confirm())
    assert(env:count("ConfirmCommoditiesPurchase") == 1)
    env.engine:OnEvent("COMMODITY_PURCHASED", 99, 4)
    assert(env.engine.order)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 4)
    assert(not env.engine.order and #env.engine.results == 0)
end

do
    local env = setup()
    local result = commoditySearch(env)
    assert(env.engine:Prepare(result, 1))
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 80, 80)
    assert(#env.engine.quickResults == 0 and env:count("ConfirmCommoditiesPurchase") == 0)
    assert(env.engine:Confirm())
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED")
    assert(env.engine.order and #env.engine.quickResults == 0)
    env.engine:OnEvent("COMMODITY_PURCHASED", result.id, 1)
    local receipt = env.engine.quickResults[1]
    assert(receipt.status == "완료" and receipt.id == result.id and receipt.quantity == 1 and receipt.total == 80)
    assert(not env.engine.order and #env.engine.results == 0)

    result = commoditySearch(env)
    assert(env.engine:Prepare(result, 1))
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 80, 80)
    assert(env.engine:Confirm())
    env.engine:OnEvent("COMMODITY_PURCHASE_FAILED")
    local failed = env.engine.quickResults[1]
    assert(failed.status == "실패" and failed.quantity == nil and failed.total == nil)
    assert(env.engine.quickResults[2] == receipt)

    result = commoditySearch(env)
    assert(env.engine:Prepare(result, 1))
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 80, 80)
    assert(env.engine:Confirm())
    env.engine:Close()
    local unanswered = env.engine.quickResults[1]
    assert(unanswered.status == "응답 오류" and unanswered.quantity == nil and unanswered.total == nil)
    env.engine:ClearPurchaseResults()
    assert(#env.engine.quickResults == 0)
    env.engine:OnEvent("COMMODITY_PURCHASED", result.id, 1)
    assert(#env.engine.quickResults == 0 and unanswered.status == "완료")
end

do
    local env = setup()
    local result = commoditySearch(env)
    assert(env.engine:Prepare(result, 4))
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 91, 361)
    assert(not env.engine:Confirm())
    assert(env:count("CancelCommoditiesPurchase") == 1 and #env.engine.results == 0)
end

do
    local env = setup()
    local result = commoditySearch(env)
    assert(env.engine:Prepare(result, 1))
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 80, 80)
    env.duration = 0
    assert(not env.engine:Confirm())
    assert(env:count("ConfirmCommoditiesPurchase") == 0)
    assert(not env.engine.order)
end

do
    local env = setup()
    local result = commoditySearch(env)
    assert(env.engine:Prepare(result, 1))
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 80, 80)
    env.engine:Close()
    assert(not env.engine:Confirm() and #env.engine.results == 0)
    assert(env:count("ConfirmCommoditiesPurchase") == 0)
end

do
    local env = setup()
    local result = commoditySearch(env)
    assert(env.engine:Prepare(result, 1))
    env.engine:ExternalQuery(true)
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 80, 80)
    assert(not env.engine:Confirm())
    assert(env:count("CancelCommoditiesPurchase") == 0)
end

do
    local env = setup()
    local result = commoditySearch(env)
    assert(env.engine:Prepare(result, 1))
    env.engine:Cancel()
    assert(not env.engine:Prepare(result, 1))
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 80, 80)
    assert(not env.engine.order and env:count("CancelCommoditiesPurchase") == 1)
    assert(env:count("ConfirmCommoditiesPurchase") == 0)
    env.money = 79
    assert(not env.engine:Prepare(result, 1))
    assert(env:count("StartCommoditiesPurchase") == 1)
end

do
    local env = setup()
    local key1 = { itemID = 2, itemLevel = 10, itemSuffix = 21, battlePetSpeciesID = 0 }
    local key2 = { itemID = 2, itemLevel = 12, itemSuffix = 34, battlePetSpeciesID = 0 }
    env.browse = { { itemKey = key1 }, { itemKey = key2 }, { itemKey = { itemID = 3 } } }
    env.items = {
        [10] = {
            { auctionID = 10, buyoutAmount = 90, quantity = 1 },
            { auctionID = 11, minBid = 2, quantity = 1 },
            { auctionID = 12, buyoutAmount = 15, quantity = 1, containsOwnerItem = true },
            { auctionID = 13, buyoutAmount = 101, quantity = 1 },
            { auctionID = 15, buyoutAmount = 101, quantity = 2 },
        },
        [12] = { { auctionID = 14, buyoutAmount = 100, quantity = 1 } },
    }
    env.ready = false
    assert(env.engine:Scan({ { id = 2, name = "Sword", cap = 100 } }))
    env:advance(1)
    assert(#env.calls == 0)
    env.ready = true
    env:advance(1)
    env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    env:advance(1)
    env.engine:OnEvent("ITEM_SEARCH_RESULTS_UPDATED", key2)
    assert(env.engine.scan and #env.engine.results == 0)
    env.engine:OnEvent("ITEM_SEARCH_RESULTS_UPDATED", key1)
    env:advance(1)
    env.engine:OnEvent("ITEM_SEARCH_RESULTS_UPDATED", key2)
    assert(not env.engine.scan and #env.engine.results == 4)
    assert(env.engine.results[1].auctionID == 12 and not env.engine:Prepare(env.engine.results[1]))
    assert(env.engine.results[2].auctionID == 10 and env.engine.results[3].auctionID == 14)
    assert(env.engine.results[4].auctionID == 15 and not env.engine:Prepare(env.engine.results[4]))
    assert(env.engine:Prepare(env.engine.results[3]))
    assert(env:count("PlaceBid") == 0)
    assert(env.engine:Confirm())
    assert(not env.engine:Confirm())
    local call = env.calls[#env.calls]
    assert(call[1] == "PlaceBid" and call[2] == 14 and call[3] == 100)
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 14)
    assert(#env.engine.results == 3 and not env.engine.order)
    assert(env.engine:Prepare(env.engine.results[2]))
    env.items[10][1].buyoutAmount = 95
    assert(not env.engine:Confirm() and env:count("PlaceBid") == 1)
end

do
    local env = setup()
    env.browse = { { itemKey = { itemID = 1 } } }
    env.partial = true
    assert(env.engine:Scan({ { id = 1, name = "Ore", cap = 100 } }))
    env:advance(1)
    env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    env:advance(1)
    assert(env:count("RequestMoreBrowseResults") == 1)
    env:advance(10)
    assert(not env.engine.scan and env.engine.partial)
end

do
    local env = setup()
    env.browse = { { itemKey = { itemID = 1 } } }
    env.commodities = { { unitPrice = 99, quantity = 1 } }
    assert(env.engine:Scan({ { id = 1, name = "Ore", cap = 499 } }, true))
    env:advance(1)
    env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    env:advance(1)
    env.partial = true
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    env:advance(1)
    assert(env:count("RequestMoreCommoditySearchResults") == 1)
    env.commodities[2] = { unitPrice = 100, quantity = 4 }
    env.partial = false
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_ADDED", 1)
    assert(env.engine.partial and #env.engine.results == 1 and env.engine.results[1].available == 5)
end

local watchedKey = { itemID = 1, itemLevel = 0 }
local function watchSetup(available, cap, intervalMs)
    local env = setup()
    env.browse = { { itemKey = watchedKey }, { itemKey = { itemID = 2 } } }
    env.commodities = { { unitPrice = 20, quantity = available or 5 } }
    assert(env.engine:StartWatch({ id = 1, name = "Ore", cap = cap or 2000, intervalMs = intervalMs }))
    return env
end

local function watchResults(env, event)
    local interval = (env.engine.watch.condition.intervalMs or addon.DEFAULT_WATCH_INTERVAL_MS) / 1000
    if not env.engine.watch.commodityKey then
        env:advance(interval)
        env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    end
    env:advance(interval)
    env.engine:OnEvent(event or "COMMODITY_SEARCH_RESULTS_UPDATED", event and watchedKey or 1)
end

do
    local env = watchSetup(nil, 100)
    local soundPath = "Interface\\AddOns\\ForeverBidWatch\\CashRegister.ogg"
    env.commodities = { { unitPrice = 101, quantity = 1 } }
    watchResults(env)
    assert(#sounds == 0, "A scan without matches must be silent")

    env:advance(0.66)
    env.commodities = { { unitPrice = 20, quantity = 2 } }
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(#sounds == 1 and sounds[1] == soundPath, "A new watch result must alert")

    env:advance(1.01)
    assert(#env.engine:VisibleResults() == 0)
    env.commodities[1].quantity = 4
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(#sounds == 1, "An existing row's quantity update must be silent")

    env:advance(0.66)
    env.commodities[2] = { unitPrice = 30, quantity = 1 }
    env.commodities[3] = { unitPrice = 40, quantity = 1 }
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(#sounds == 2, "Multiple new rows in one scan must trigger one alert")
end

do
    local env = watchSetup(nil, 100)
    env.money = 240
    env.commodities = {
        { unitPrice = 20, quantity = 100, containsAccountItem = true },
        { unitPrice = 20, quantity = 15 },
        { unitPrice = 101, quantity = 20 },
    }
    watchResults(env)
    local candidate = env.engine:GetCandidate()
    assert(candidate.quantity == 12 and candidate.total == 240, "Instant buy uses the unit cap and available balance")
    assert(env.engine:BuyCandidate() and env.calls[#env.calls][3] == 12)
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 240)
    assert(env:count("ConfirmCommoditiesPurchase") == 1 and env.calls[#env.calls][3] == 12)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 12)
    assert(env.engine.watch and env.engine.quickResults[1].quantity == 12)
end

do
    local env = watchSetup(5)
    env.commodities = { { unitPrice = 20, quantity = 2 } }
    watchResults(env)
    env:advance(0.66)
    env.commodities = { { unitPrice = 20, quantity = 4 }, { unitPrice = 30, quantity = 1 } }
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    local rows = env.engine:VisibleResults()
    assert(#rows == 2 and rows[1].quantity == 4)
    local oldListing = rows[1].listing

    env:advance(0.66)
    env.commodities = { { unitPrice = 40, quantity = 3 } }
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    rows = env.engine:VisibleResults()
    assert(#rows == 3 and rows[1].quantity == 4 and rows[3].unitPrice == 40, "Different price rows must coexist until they expire")
    assert(not env.engine:GetCandidate(nil, oldListing) and env.engine:GetCandidate().unitPrice == 40)

    env:advance(0.33)
    assert(#env.engine:VisibleResults() == 3, "A quantity update must restart that row's one-second display window")
    env:advance(0.02)
    rows = env.engine:VisibleResults()
    assert(#rows == 1 and rows[1].unitPrice == 40, "Unrefreshed rows must disappear after one second")
    env:advance(0.64)
    assert(#env.engine:VisibleResults() == 1)
    env:advance(0.02)
    assert(#env.engine:VisibleResults() == 0 and env.engine:GetCandidate(), "Hiding rows must preserve the instant-buy window")
    env:advance(1)
    assert(not env.engine:GetCandidate())
end

do
    local env = watchSetup(2)
    watchResults(env)
    env:advance(0.66)
    assert(env:count("SendSearchQuery") == 2 and env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(#env.engine:VisibleResults() == 0, "The response from a search sent before the purchase must not restore cleared rows")

    env:advance(0.4)
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    env:advance(0.26)
    assert(env:count("SendSearchQuery") == 3)
    env.commodities = { { unitPrice = 15, quantity = 4 } }
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    local rows = env.engine:VisibleResults()
    assert(#rows == 1 and rows[1].unitPrice == 15, "The next search can populate the list while the purchase is pending")
end

-- The same clock must keep running across quote, confirmation, and order completion.
for _, outcome in ipairs({ "COMMODITY_PURCHASED", "COMMODITY_PURCHASE_FAILED", "timeout" }) do
    local env = watchSetup(2, nil, 200)
    watchResults(env)
    local started = env.now
    env:advance(0.05)
    assert(env.engine:BuyCandidate())
    for tick = 1, 7 do
        env:advance(started + tick * 0.2 + 0.001 - env.now)
        assert(env:count("SendSearchQuery") == tick + 1)
        assert(math.abs(env.engine.lastRequestAt - started - tick * 0.2) < 0.000001)
        env:advance(0.04)
        env.commodities[1].quantity = tick + 2
        env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
        assert(env.engine:VisibleResults()[1].quantity == tick + 2)
        if tick == 3 then env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40) end
        if tick == 4 and outcome ~= "timeout" then env.engine:OnEvent(outcome, 1, 2) end
        if env.engine.order then assert(not env.engine:BuyCandidate()) end
    end
    assert(not env.engine.order and env.engine:GetCandidate().quantity == 9)
    assert(env:count("StartCommoditiesPurchase") == 1 and env:count("ConfirmCommoditiesPurchase") == 1)
    assert(#env.engine.quickResults == 1)
end

for _, intervalMs in ipairs({ 400, 900 }) do
    local env = watchSetup(2, nil, intervalMs)
    watchResults(env)
    local started = env.now
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    env:advance(0.651)
    assert(not env.engine.order and env.engine.quickResults[1].status == "응답 오류")
    local searches = env:count("SendSearchQuery")
    -- At timeout the 400 ms query is in flight, while the 900 ms query is still queued.
    local due = started + (intervalMs == 400 and 0.8 or 0.9)
    env:advance(due - env.now - 0.001)
    assert(env:count("SendSearchQuery") == searches)
    env:advance(0.002)
    assert(env:count("SendSearchQuery") == searches + 1)
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(env.engine:GetCandidate() and env:count("ConfirmCommoditiesPurchase") == 1)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 2)
    assert(#env.engine.quickResults == 1 and env.engine.quickResults[1].status == "완료")
end

for _, state in ipairs({ "queued", "sent", "stopped", "throttled" }) do
    local env = watchSetup(2)
    watchResults(env)
    env:advance(state == "queued" and 0.3 or 0.66)
    local scan = env.engine.scan
    local due = env.engine.lastRequestAt + 0.65
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    env.engine:OnEvent("COMMODITY_PURCHASE_FAILED")
    local searches = env:count("SendSearchQuery")
    assert(env.engine.scan == scan and not env.engine.unanswered, "Purchase failure must not reset the watch")
    env:advance(0.2)
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(not env.engine:GetCandidate())
    if state == "stopped" then env.engine:Stop() end
    if state == "throttled" then env.ready = false end
    env:advance(due - env.now - 0.001)
    assert(env:count("SendSearchQuery") == searches)
    env:advance(0.002)
    if state == "stopped" or state == "throttled" then
        assert(env:count("SendSearchQuery") == searches)
        env.ready = true
        env:advance(0.65)
        assert(env:count("SendSearchQuery") == searches + (state == "throttled" and 1 or 0))
    else
        assert(env:count("SendSearchQuery") == searches + 1)
        assert(math.abs(env.calls[#env.calls].at - due) < 0.000001)
        env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
        assert(env.engine:GetCandidate())
    end
    assert(env:count("StartCommoditiesPurchase") == 1)
end

do
    local env = watchSetup(2)
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.onCall = function(method)
        if method == "ConfirmCommoditiesPurchase" then env.engine:OnEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED") end
    end
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    assert(not env.engine.order and env.engine.watch, "A rejected confirmation must immediately release the order")
    assert(env.engine.quickResults[1].status == "실패")

    env.onCall = nil
    env:advance(0.66)
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 2)
    assert(env:count("ConfirmCommoditiesPurchase") == 2 and env.engine.quickResults[1].status == "완료")
end

do
    local env = watchSetup(1)
    env.items = { [0] = { { auctionID = 7, buyoutAmount = 40, quantity = 1 } } }
    watchResults(env, "ITEM_SEARCH_RESULTS_UPDATED")
    env.onCall = function(method)
        if method == "PlaceBid" then env.engine:OnEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED") end
    end
    env.engine:BuyCandidate()
    assert(not env.engine.order and env.engine.watch and env.engine.quickResults[1].status == "실패")
    env.onCall = nil
    watchResults(env, "ITEM_SEARCH_RESULTS_UPDATED")
    assert(env.engine:BuyCandidate() and env:count("PlaceBid") == 2)
end

do
    local env = watchSetup(2)
    watchResults(env)
    assert(env.engine:GetCandidate().total == 40)
    env:advance(0.64)
    assert(env:count("SendSearchQuery") == 1)
    assert(env.engine:VisibleResults()[1].unitPrice == 20 and env.engine:BuyCandidate())
    env:advance(0.02)
    assert(env:count("SendSearchQuery") == 2, "A buyable result must still be refreshed after 650 ms")
    assert(#env.engine:VisibleResults() == 0 and env.engine.watch, "Immediate purchase must clear the old list without stopping the watch")
    env.commodities = { { unitPrice = 15, quantity = 4 } }
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(env.engine:VisibleResults()[1].unitPrice == 15 and not env.engine:GetCandidate())

    env:advance(0.60)
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    assert(env:count("ConfirmCommoditiesPurchase") == 1)
    env:advance(0.06)
    assert(env:count("SendSearchQuery") == 3)
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 2)
    assert(env.engine.watch and not env.engine:GetCandidate())
    env:advance(0.66)
    assert(env:count("SendSearchQuery") == 4)
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(env.engine:GetCandidate().quantity == 4)
    env:advance(0.66)
    assert(env:count("SendSearchQuery") == 5)
    env.engine:Stop()
    assert(env.engine:VisibleResults()[1].unitPrice == 15, "Stopping a refresh must retain the last complete results")
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    env:advance(2)
    assert(env:count("SendSearchQuery") == 5)
end

do
    local env = watchSetup()
    env.commodities = { { unitPrice = 20, quantity = 4, containsOwnerItem = true, numOwnerItems = 4 } }
    watchResults(env)
    local rows = env.engine:VisibleResults()
    assert(#rows == 1 and rows[1].quantity == 4 and rows[1].price == 80)
    assert(env.engine.watch and not env.engine:BuyCandidate())
end

do
    local env = watchSetup(5)
    env.ready = false
    env:advance(0.64)
    assert(not env.checks)
    env:advance(1.32)
    assert(env.checks == 3 and #env.calls == 0)
    env.ready = true
    env:advance(0.66)
    env:advance(2)
    assert(env:count("SendBrowseQuery") == 1 and env:count("SendSearchQuery") == 0)
    env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    env:advance(0.66)
    assert(env:count("SendSearchQuery") == 1 and env.calls[2][2] == watchedKey)
    assert(env.calls[2].at - env.calls[1].at >= 0.65 - 0.000001)
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    local watch = env.engine.watch
    assert(watch.candidate.quantity == 5 and watch.candidate.total == 100)
    env:advance(1)
    assert(env:count("SendBrowseQuery") == 1)
    assert(env.engine:BuyCandidate() and not env.engine:BuyCandidate())
    assert(env:count("StartCommoditiesPurchase") == 1 and env:count("ConfirmCommoditiesPurchase") == 0)
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 19, 95)
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 19, 95)
    assert(env:count("ConfirmCommoditiesPurchase") == 1 and env.engine.order.quantity == 5)
    env.engine:OnEvent("COMMODITY_PURCHASE_SUCCEEDED")
    assert(#env.engine.quickResults == 0)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 3)
    local receipt = env.engine.quickResults[1]
    assert(receipt.quantity == 3)
    assert(receipt.requestedUnitPrice == 20 and receipt.requestedQuantity == 5, "Keep the instant-buy values even if the quote or confirmed quantity changes")
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    env:advance(0.66)
    env.commodities[1].quantity = 4
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(env:count("SendBrowseQuery") == 1 and env:count("SendSearchQuery") == 3)
    assert(watch.candidate.quantity == 4)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 80)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 4)
    assert(env.engine.watch == watch and env.engine.quickResults[1].quantity == 4)
    assert(not env.engine:GetCandidate(watch.condition))
end

do
    local env = watchSetup(1)
    env.commodities = {}
    env:advance(0.65)
    assert(env:count("SendBrowseQuery") == 1)
    env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    env:advance(0.64)
    assert(env:count("SendSearchQuery") == 0)
    env:advance(0.02)
    assert(env:count("SendSearchQuery") == 1)
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    env:advance(0.63)
    assert(env:count("SendSearchQuery") == 1)
    env:advance(0.02)
    assert(env:count("SendBrowseQuery") == 1 and env:count("SendSearchQuery") == 2)
    env:advance(2)
    assert(env:count("SendSearchQuery") == 2)
    local spacing = env.calls[3].at - env.calls[2].at
    assert(spacing >= 0.65 - 0.000001 and spacing < 0.67)
end

do
    local env = watchSetup(5)
    env.commodities = { { unitPrice = 20, quantity = 2 } }
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    env.engine:OnEvent("COMMODITY_PURCHASE_SUCCEEDED")
    env:advance(0.66)
    assert(not env.engine.order, "The native commodity success event must release the completed order")
    assert(env.engine.quickResults[1].status == "완료" and env.engine.quickResults[1].quantity == nil)

    env:advance(0.15)
    env.commodities = { { unitPrice = 18, quantity = 4 } }
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(env.engine:GetCandidate().quantity == 4 and env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 18, 72)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 2)
    assert(env.engine.order and env.engine.order.quantity == 4, "A delayed quantity event must not finish the next order")
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 4)
    assert(not env.engine.order and env.engine.quickResults[1].quantity == 4)
    env.engine:OnEvent("COMMODITY_PURCHASE_SUCCEEDED")
    env:advance(0.66)
    assert(not env.engine.order and env.engine.watch and env:count("ConfirmCommoditiesPurchase") == 2)
end

do
    local env = watchSetup(1)
    watchResults(env)
    local renders = 0
    env.engine.changed = function() renders = renders + 1 end
    assert(env.engine:BuyCandidate())
    assert(env:count("StartCommoditiesPurchase") == 1 and env.calls[#env.calls][4] == 20)
    assert(renders == 0 and not env.engine:BuyCandidate(), "The request must return before rendering and reserve the order immediately")
    assert(env:count("ConfirmCommoditiesPurchase") == 0)
    env.ready = false
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 20)
    assert(env:count("ConfirmCommoditiesPurchase") == 1 and renders == 0)
    env:advance(0)
    assert(renders == 1, "Updates from the same frame must render together after dispatch")
end

do
    local env = watchSetup(1)
    watchResults(env)
    env.onCall = function(method)
        if method == "StartCommoditiesPurchase" then
            env.engine:OnEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
        end
    end
    assert(env.engine:BuyCandidate())
    assert(not env.engine.order and env.engine.scan and #env.engine.quickResults == 0)
    assert(env.engine.message == "경매장이 견적 요청을 처리하지 못했습니다.")
    assert(env:count("StartCommoditiesPurchase") == 1 and env:count("ConfirmCommoditiesPurchase") == 0)
end

do
    local env = watchSetup()
    env:advance(1)
    env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    env:advance(1)
    env.partial = true
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(not env.engine.watch.candidate)
    env:advance(1)
    env.partial = false
    env.commodities[1].quantity = 6
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_ADDED", 1)
    assert(env.engine.watch.candidate.quantity == 6)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 120)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 2)
    env.commodities[1].quantity = 100
    watchResults(env)
    assert(env.engine.watch.candidate.quantity == 100, "Each refresh must use the current stock")
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 2000)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 2)
    env.commodities = {}
    watchResults(env)
    assert(env.engine.watch and not env.engine:BuyCandidate())
end

do
    local env = watchSetup(2)
    env.items = { [0] = {
        { auctionID = 1, buyoutAmount = 5, quantity = 3, containsOwnerItem = true },
        { auctionID = 2, buyoutAmount = 20, quantity = 1 },
    } }
    watchResults(env, "ITEM_SEARCH_RESULTS_UPDATED")
    assert(env.engine.watch.candidate.result.auctionID == 2)
    env.items[0][2].buyoutAmount = 21
    assert(not env.engine:BuyCandidate() and env:count("PlaceBid") == 0)
    assert(#env.engine.quickResults == 0 and env.engine.message:find("가격이나 수량이 바뀌었거나", 1, true))
    assert(#env.engine:VisibleResults() == 2, "Rejected validation must leave the results visible")
    watchResults(env, "ITEM_SEARCH_RESULTS_UPDATED")
    assert(env.engine:BuyCandidate() and not env.engine:BuyCandidate())
    assert(#env.engine:VisibleResults() == 0, "A submitted item buyout must clear the results")
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 1)
    assert(env.engine.order and env.engine.order.result.auctionID == 2)
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 2)
    assert(env.engine.watch and not env.engine.order and env:count("PlaceBid") == 1)
end

do
    local env = watchSetup()
    env.items = { [0] = {
        { auctionID = 1, buyoutAmount = 5, quantity = 3 },
        { auctionID = 2, buyoutAmount = 20, quantity = 1 },
    } }
    watchResults(env, "ITEM_SEARCH_RESULTS_UPDATED")
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 1)
    env.items[0] = {
        { auctionID = 3, buyoutAmount = 1, quantity = 1 },
        { auctionID = 2, buyoutAmount = 20, quantity = 1 },
    }
    watchResults(env, "ITEM_SEARCH_RESULTS_UPDATED")
    assert(env.engine.watch.candidate.result.auctionID == 3, "New listings must be eligible on the next refresh")
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 3)
    assert(env.engine.watch and not env.engine:BuyCandidate())
end

do
    local env = watchSetup(2)
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 21, 40)
    assert(env:count("ConfirmCommoditiesPurchase") == 0 and #env.engine.quickResults == 0)
    assert(env.engine.message == "가격 또는 구매 가능 수량이 바뀌었습니다.")
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.duration = 0
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    assert(env:count("ConfirmCommoditiesPurchase") == 0)
    assert(#env.engine.quickResults == 0 and env.engine.message == "견적이 만료됐습니다.")
    watchResults(env)
    env.duration = 4
    assert(env.engine:BuyCandidate())
    env.money = 39
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    assert(env:count("ConfirmCommoditiesPurchase") == 0)
    assert(#env.engine.quickResults == 0 and env.engine.message == "소지한 골드가 부족합니다." and env.engine.watch)
end

do
    local env = watchSetup(2)
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:Stop(true)
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 2)
    env:advance(2)
    assert(not env.engine.watch and env:count("SendSearchQuery") == 1)
    assert(env.engine.quickResults[1].status == "완료")
end

do
    local env = watchSetup(2)
    watchResults(env)
    local condition = env.engine.watch.condition
    env.engine:Stop()
    assert(not env.engine:GetCandidate(condition))
    assert(env.engine:StartWatch(condition))
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:Stop()
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    env:advance(10)
    assert(env:count("ConfirmCommoditiesPurchase") == 0 and env:count("SendBrowseQuery") == 2)
end

do
    local env = watchSetup(2)
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 21, 42)
    env:advance(10)
    assert(env.engine.quickResults[1].status == "응답 오류" and env.engine.watch)
    assert(env.engine.quickResults[1].message:find("가격이 바뀌어", 1, true))
    assert(env:count("ConfirmCommoditiesPurchase") == 1 and env:count("SendBrowseQuery") == 1)
    env.engine:OnEvent("COMMODITY_PURCHASED", 99, 1)
    assert(env.engine.quickResults[1].status == "응답 오류")
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 1)
    assert(env.engine.quickResults[1].status == "완료" and env.engine.quickResults[1].quantity == 1)
    assert(env.engine.watch and env.engine.scan and env:count("SendBrowseQuery") == 1)
    assert(env:count("SendSearchQuery") == 4, "Retry on the first tick after the eight-second search timeout")
    env.commodities[1].quantity = 1
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(env.engine.scan and not env.engine.unanswered)
    assert(env.engine.watch and #env.engine:VisibleResults() == 1 and env.engine:GetCandidate().quantity == 1)
    env:advance(1)
    assert(env:count("SendSearchQuery") == 5 and env:count("ConfirmCommoditiesPurchase") == 1)
end

do
    local env = watchSetup(1)
    env.onCall = function(method)
        if method == "SendBrowseQuery" then env.engine:OnEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED") end
    end
    env:advance(1)
    assert(env.engine.watch and env.engine.scan and not env.engine.unanswered)
    env.onCall = nil
    env:advance(1)
    assert(env:count("SendBrowseQuery") == 2)
end

do
    local env = watchSetup(2)
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    env:advance(0.66)
    local first = env.engine.quickResults[1]
    assert(first.status == "응답 오류" and env:count("StartCommoditiesPurchase") == 1)
    env.commodities[1].quantity = 5
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(env.engine:BuyCandidate() and env:count("StartCommoditiesPurchase") == 2)
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 100)
    assert(env:count("ConfirmCommoditiesPurchase") == 2)
    env.engine:OnEvent("AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION", "Ore", 2)
    assert(first.status == "응답 오류" and env.engine.order)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 2)
    assert(first.status == "응답 오류" and env.engine.order, "An ambiguous reply must not finish the retry")
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 5)
    assert(env.engine.quickResults[1].quantity == 5 and not env.engine.order)
end

do
    local env = watchSetup(3)
    env.items = { [0] = {
        { auctionID = 1, buyoutAmount = 10, quantity = 2 },
        { auctionID = 2, buyoutAmount = 20, quantity = 2 },
        { auctionID = 3, buyoutAmount = 30, quantity = 1 },
    } }
    watchResults(env, "ITEM_SEARCH_RESULTS_UPDATED")
    assert(env.engine:BuyCandidate())
    env:advance(8.01)
    assert(env.engine.quickResults[1].status == "응답 오류" and env.engine.watch)
    env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    env:advance(1)
    env.engine:OnEvent("ITEM_SEARCH_RESULTS_UPDATED", watchedKey)
    assert(env.engine:GetCandidate().result.auctionID == 1, "An unconfirmed listing must be eligible again")
    assert(env.engine:BuyCandidate(nil, env.engine.results[2]))
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 1)
    assert(env.engine.order.result.auctionID == 2)
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 2)
    assert(env.engine.watch and not env.engine.order and env.engine.quickResults[2].status == "완료")
end

do
    local env = watchSetup(2)
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    env:advance(8.01)
    env.engine:ExternalQuery(true, "ConfirmCommoditiesPurchase")
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 2)
    assert(env.engine.quickResults[1].status == "응답 오류" and not env.engine:BuyCandidate())
end

for _, receivesReply in ipairs({ true, false }) do
    local env = watchSetup(2)
    env:advance(1)
    env.engine:Stop()
    local condition = { id = 2, name = "Cloth", cap = 25 }
    assert(env.engine:StartWatch(condition), "Restarting must be accepted before the old search replies")
    env:advance(1)
    assert(env:count("SendBrowseQuery") == 1 and env:count("SendSearchQuery") == 0)
    if receivesReply then
        env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    else
        env:advance(7)
    end
    env:advance(1)
    assert(env:count("SendBrowseQuery") == 2 and env:count("SendSearchQuery") == 0)
    assert(env.calls[#env.calls][2].searchString == condition.name)
end

do
    local env = setup()
    env.browse = { { itemKey = watchedKey }, { itemKey = { itemID = 2 } } }
    local keys
    assert(env.engine:FindItems(nil, function(results) keys = results end))
    env:advance(1)
    assert(env:count("SearchForFavorites") == 1 and env:count("SendBrowseQuery") == 0)
    env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    assert(#keys == 1 and keys[1] == watchedKey and not env.engine.scan)
end

do
    local env = watchSetup(1)
    watchResults(env)
    local watch = env.engine.watch
    assert(watch.candidate.quantity == 1 and env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 20)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 1)
    assert(env.engine.watch == watch and not env.engine.order)
    watchResults(env)
    assert(watch.candidate.quantity == 1 and env:count("ConfirmCommoditiesPurchase") == 1)
    env.engine:Stop()
    assert(not env.engine.watch and not env.engine:BuyCandidate())
    env:advance(4)
    assert(env:count("SendBrowseQuery") == 1 and env:count("SendSearchQuery") == 2
        and env:count("ConfirmCommoditiesPurchase") == 1)
end

do
    local env = watchSetup()
    env.items = { [0] = {
        { auctionID = 1, buyoutAmount = 5, quantity = 3 },
        { auctionID = 2, buyoutAmount = 10, quantity = 1 },
        { auctionID = 3, buyoutAmount = 20, quantity = 2 },
    } }
    watchResults(env, "ITEM_SEARCH_RESULTS_UPDATED")
    assert(env.engine:GetCandidate(nil, env.engine.results[1]).quantity == 3)
    assert(env.engine:BuyCandidate(nil, env.engine.results[3]))
    local call = env.calls[#env.calls]
    assert(call[1] == "PlaceBid" and call[2] == 3 and call[3] == 20)
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 3)
    assert(env.engine.watch and env.engine.scan)
end

do
    local env = watchSetup(1)
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env:advance(0.649)
    assert(env.engine.order and env.engine.order.stage == "waiting")
    env:advance(0.002)
    assert(env.engine.watch and env.engine.scan and not env.engine.order)
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 20)
    assert(env:count("ConfirmCommoditiesPurchase") == 0)
end

do
    local env = watchSetup()
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 100)
    env.engine:OnEvent("COMMODITY_PURCHASED", 1, 3)
    local watch = env.engine.watch
    assert(watch == env.engine.watch and not env.engine.order)
    env.commodities = {}
    watchResults(env)
    assert(env.engine.watch == watch and not watch.candidate)
    env.commodities = { { unitPrice = 22, quantity = 6 } }
    watchResults(env)
    assert(watch.candidate.quantity == 6 and env:count("ConfirmCommoditiesPurchase") == 1)
end

do
    local env = setup()
    local keyA, keyB = { itemID = 1, itemLevel = 1 }, { itemID = 2, itemLevel = 2 }
    local conditions = {
        { id = 1, name = "First", cap = 25 },
        { id = 2, name = "Second", cap = 25 },
    }
    env.browse = { { itemKey = keyA }, { itemKey = keyB } }
    env.items = {
        { { auctionID = 11, buyoutAmount = 5, quantity = 1 }, { auctionID = 12, buyoutAmount = 6, quantity = 1 } },
        { { auctionID = 21, buyoutAmount = 9, quantity = 2 }, { auctionID = 22, buyoutAmount = 10, quantity = 1 } },
    }
    assert(env.engine:Scan(conditions))
    for _, key in ipairs({ keyA, keyB }) do
        env:advance(1)
        env.engine:OnEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
        env:advance(1)
        env.engine:OnEvent("ITEM_SEARCH_RESULTS_UPDATED", key)
    end
    assert(env.engine:BuyAll(conditions))
    assert(env.calls[#env.calls][2] == 11 and not env.engine:BuyAll(conditions))
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 11)
    env:advance(1)
    assert(env:count("PlaceBid") == 1 and env.engine:GetCandidate(conditions[1]).result.auctionID == 12)
    assert(env.engine:BuyAll(conditions) and env.calls[#env.calls][2] == 12)
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 12)
    assert(env.engine:BuyAll(conditions))
    assert(env.calls[#env.calls][2] == 21)
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 21)
    assert(not env.engine.watch and env.engine:GetBatchCandidate(conditions).result.auctionID == 22)
    assert(env.engine:BuyAll(conditions) and env.calls[#env.calls][2] == 22)
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 22)
    assert(env.engine.watch and env.engine.watch.condition.id == 2 and env.engine.scan)
    env.engine:Stop()
    assert(not env.engine:BuyAll(conditions) and env:count("PlaceBid") == 4)
end

do
    local env = setup()
    local listing = commoditySearch(env)
    local condition = { id = listing.id, cap = listing.cap }
    assert(env.engine:BuyAll({ condition }))
    assert(not env.engine.watch and not env.engine.scan)
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 95, 660)
    assert(env:count("ConfirmCommoditiesPurchase") == 1 and not env.engine.watch)
    env.engine:OnEvent("COMMODITY_PURCHASED", listing.id, 2)
    assert(env.engine.watch and env.engine.watch.condition.name == "Ore")
    assert(env.engine.scan.watched and env:count("StartCommoditiesPurchase") == 1)
end

do
    local env = setup()
    local listing = commoditySearch(env)
    local condition = { id = listing.id, cap = listing.cap }
    assert(env.engine:BuyCandidate(condition, listing))
    env:advance(8.01)
    assert(env.engine.watch and env.engine.scan)
    assert(#env.engine.quickResults == 0 and env:count("ConfirmCommoditiesPurchase") == 0)
end

do
    local env = setup()
    local listing = commoditySearch(env)
    local condition = { id = listing.id, cap = listing.cap }
    assert(env.engine:BuyAll({ condition }))
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 80, 80)
    env.engine:Stop()
    env.engine:OnEvent("COMMODITY_PURCHASED", listing.id, 1)
    assert(not env.engine.watch and not env.engine.scan)
end

do
    local env = setup()
    local listing = commoditySearch(env)
    local condition = { id = listing.id, cap = listing.cap }
    assert(env.engine:BuyCandidate(condition, listing))
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 80, 80)
    env:advance(0.649)
    assert(env.engine.order and #env.engine.quickResults == 0)
    env:advance(0.002)
    assert(env.engine.quickResults[1].status == "응답 오류")
    assert(env.engine.watch and env.engine.scan and env:count("ConfirmCommoditiesPurchase") == 1)
end

do
    local env = watchSetup(2)
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    local event = "AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION"
    env.engine:OnEvent(event, "Ore", 3)
    env.engine:OnEvent(event, "|Hitem:99|h[Ore]|h", 2)
    assert(env.engine.order)
    env.engine:OnEvent(event, "|Hitem:1|h[Ore]|h", 2)
    env:advance(1)
    assert(not env.engine.order and #env.engine.quickResults == 1)
    assert(env.engine.quickResults[1].status == "완료" and env.engine.quickResults[1].quantity == 2)
end

do
    ERR_AUCTION_WON_S = "%s 경매에 낙찰되었습니다."
    ERR_AUCTION_COMMODITY_WON_S = "낙찰 (%2$d개) %1$s."
    local env = watchSetup(5)
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 100)
    env.engine:OnEvent("CHAT_MSG_SYSTEM", "낙찰 (3개) |cffabcdef[Ore]|r.")
    assert(not env.engine.order and env.engine.quickResults[1].quantity == 3)
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 100)
    env:advance(0.66)
    local receipt = env.engine.quickResults[1]
    assert(receipt.status == "응답 오류")
    env.engine:OnEvent("CHAT_MSG_SYSTEM", "Ore 경매에 낙찰되었습니다.")
    assert(receipt.status == "완료" and not receipt.quantity and not receipt.total)
    assert(#env.engine.quickResults == 2)
    env:advance(8.1)
    assert(not env.engine.commoditySuccessOnly[1])
end

-- Replay the live sequence for orders 36, 37 and 39, including a previous unanswered order.
for _, delay in ipairs({ 0.713, 0.665, 0.773 }) do
    local env = watchSetup(1, nil, 850)
    env.commodities[1].unitPrice = 11
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 11, 11)
    env:advance(16)
    local old = env.engine.quickResults[1]
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 11, 11)
    env:advance(delay)
    local receipt = env.engine.quickResults[1]
    env.engine:OnEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 0)
    env.engine:OnEvent("AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION", "Ore", 1)
    env.engine:OnEvent("COMMODITY_PURCHASE_SUCCEEDED")
    assert(receipt.status == "완료" and receipt.quantity == 1 and receipt.total == 11)
    assert(old.status == "응답 오류" and #env.engine.pendingPurchases == 0)
    assert(#env.engine.quickResults == 2 and env:count("ConfirmCommoditiesPurchase") == 2)
end

-- A matching named win and the generic success in the same frame describe one purchase.
do
    local env = watchSetup(1)
    watchResults(env)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 20)
    env:advance(0.66)
    local first = env.engine.quickResults[1]
    env.commodities[1].quantity = 2
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(env.engine:BuyCandidate())
    env.engine:OnEvent("COMMODITY_PRICE_UPDATED", 20, 40)
    env.engine:OnEvent("AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION", "Ore", 2)
    env.engine:OnEvent("COMMODITY_PURCHASE_SUCCEEDED")
    assert(first.status == "응답 오류" and env.engine.quickResults[1].status == "완료")
end

do
    local env = watchSetup(1)
    GetTime = function() return env.now end
    date = function() return "test" end
    local db = { debugEnabled = true }
    addon.InitDebug(db, "test")
    env.commodities = {}
    watchResults(env)
    local count = db.debugLog.sequence
    for i = 1, 100 do watchResults(env) end
    assert(db.debugLog.sequence == count, "Empty watch ticks should not generate diagnostic noise")
    env.commodities = { { unitPrice = 11, quantity = 1 } }
    watchResults(env)
    watchResults(env)
    assert(db.debugLog.sequence == count + 1, "Only the change in the offer should be logged")
    env:advance(1.8)
    env.engine:OnEvent("COMMODITY_SEARCH_RESULTS_UPDATED", 1)
    assert(db.debugLog.entries[count + 2]:find("[SLOW_SEARCH]", 1, true))
end

print("Auction workflow tests passed")
