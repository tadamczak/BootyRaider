local Raider=BootyRaider
local UI=Raider.UI.ComponentsAPI
local CSR=Raider.Modules.CSR

function CSR.CreateRules(owner,options)
    local frame=UI.CreateContainer("BootyRaiderCSRRules",UIParent)
    frame:SetWidth(430);frame:SetHeight(342)
    frame:SetPoint("CENTER",UIParent,"CENTER",0,0)
    frame.title=UI.CreateHeading(frame,"CSR Rules",1,"gold","csr")
    frame.close=UI.CreateWindowButton(frame,nil,"close")
    UI.Window.StyleProjectDialog(frame,"rules")
    if Raider.Artwork then Raider.Artwork.AttachWindow(frame) end
    if UI.WindowStack then UI.WindowStack.SetOwner(frame,owner) end
    frame.close:SetScript("OnClick",function() frame:Hide() end)

    local function PositionLabel(text,y)
        local label=UI.CreateLabel(frame,nil,"OVERLAY","GameFontHighlightSmall")
        label:SetPoint("LEFT",frame,"TOPLEFT",10,-y);label:SetText(text)
        return label
    end
    frame.apply=UI.CreateCheckButton(nil,frame,"UICheckButtonTemplate")
    frame.apply:SetWidth(20);frame.apply:SetHeight(20)
    frame.apply:SetPoint("LEFT",frame,"TOPLEFT",290,-43)
    PositionLabel("Apply current rules to existing CSR",43)
    UI.AttachTooltip(frame.apply,"Apply current rules to existing CSR",
        "Recalculate existing CSR using these points and the archive time. Manual archive decisions are kept.")

    local function Number(text,y)
        PositionLabel(text,y)
        local edit=UI.CreateFramedEditBox(frame,nil,126)
        edit:SetPoint("LEFT",frame,"TOPLEFT",290,-y)
        edit:SetHeight(22);edit:SetAutoFocus(false);edit:SetMaxLetters(7)
        edit:SetScript("OnEscapePressed",function() frame:Hide() end)
        edit:SetScript("OnEnterPressed",function() this:ClearFocus() end)
        return edit
    end
    frame.days=Number("Auto archive after (days)",71)
    frame.points={}
    for index,rank in ipairs(Raider.Services.CSR.POLICY_RANKS) do
        local name=string.upper(string.sub(rank,1,1))..string.sub(rank,2)
        frame.points[rank]=Number(name.." points per unsuccessful SR",71+index*28)
    end
    frame.message=UI.CreateLabel(frame,nil,"OVERLAY","GameFontHighlightSmall")
    frame.message:SetPoint("TOPLEFT",frame,"TOPLEFT",10,-258)
    frame.message:SetWidth(410)
    frame.message:SetJustifyH("LEFT");frame.message:SetHeight(43)
    frame.message:SetTextColor(1,0.38,0.28)
    frame.save=UI.CreateButton(frame,nil,"Save",78,24)
    frame.save:SetPoint("BOTTOMRIGHT",frame,"BOTTOMRIGHT",-10,10)
    UI.StyleActionButton(frame.save)
    frame.cancel=UI.CreateButton(frame,nil,"Cancel",78,24)
    frame.cancel:SetPoint("RIGHT",frame.save,"LEFT",-8,0)
    UI.StyleActionButton(frame.cancel)
    frame.cancel:SetScript("OnClick",function() frame:Hide() end)
    frame.save:SetScript("OnClick",function()
        if not frame.revision or not frame.save:IsEnabled() then return end
        local policy={version=1,decayDays=tonumber(frame.days:GetText()),pointsByRank={}}
        for rank,edit in pairs(frame.points) do policy.pointsByRank[rank]=tonumber(edit:GetText()) end
        local checked=frame.apply:GetChecked()
        local ok,reason=options.saveCSRRules(policy,checked==true or checked==1,frame.revision,frame.revisionOwner)
        if ok then frame:Hide()
        else frame.message:SetText(tostring(reason or "Unable to save CSR rules.")) end
    end)
    function frame:Toggle()
        if self:IsShown() then self:Hide();return end
        local settings,revisionOwner=options.getCSRRules()
        local canSave,reason=options.canManageHistory()
        if settings then
            self.revision,self.revisionOwner=settings.revision,revisionOwner
            self.apply:SetChecked(settings.applyToExisting and 1 or 0)
            self.days:SetText(tostring(settings.policy.decayDays))
            for rank,edit in pairs(self.points) do edit:SetText(tostring(settings.policy.pointsByRank[rank])) end
        end
        if not settings then self.revision=nil end
        UI.SetButtonEnabled(self.save,settings~=nil and canSave==true)
        self.message:SetText(settings and (reason or "") or tostring(revisionOwner or "CSR rules are unavailable."))
        self:Show()
        if UI.WindowStack then UI.WindowStack.Raise(self,owner) end
    end
    frame:Hide()
    return frame
end
