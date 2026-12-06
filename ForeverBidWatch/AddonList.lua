local addonName = ...
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self, event)
    self:UnregisterEvent(event)
    local category = C_AddOns.GetAddOnMetadata(addonName, "Category")
    if not category or not AddonList or not AddonList.ScrollBox then return end

    hooksecurefunc(AddonList.ScrollBox, "SetDataProvider", function(_, provider)
        if not provider.GetRootNode then return end
        local compare = provider:GetRootNode().sortComparator
        if not compare then return end
        provider:SetSortComparator(function(a, b)
            local auctionA = a:GetData().category == category
            local auctionB = b:GetData().category == category
            if auctionA ~= auctionB then return auctionA end
            return compare(a, b)
        end)
        -- The tree view may already have cached the original row order.
        provider:Invalidate()
    end)
end)
