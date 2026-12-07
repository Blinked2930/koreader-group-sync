local DataStorage = require("datastorage")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local http = require("socket.http")
local https = require("ssl.https")
local json = require("json")
local ltn12 = require("ltn12")
local socketutil = require("socketutil")
local _ = require("gettext")

local AUTO_SYNC_COOLDOWN_SEC = 300 -- Push at most once every 5 minutes while actively reading

local GroupSync = WidgetContainer:extend{
    name = "groupsync",
    is_doc_only = true,
}

function GroupSync:init()
    self.settings_file = DataStorage:getSettingsDir() .. "/groupsync.lua"
    self.settings = LuaSettings:open(self.settings_file)
    self.convex_url = self.settings:readSetting("convex_url") or "https://greedy-corgi-750.convex.site"
    self.group_secret = self.settings:readSetting("group_secret") or ""
    self.username = self.settings:readSetting("username") or ""
    self.auto_sync = self.settings:readSetting("auto_sync")
    if self.auto_sync == nil then
        self.auto_sync = true
    end

    self.last_sync_time = 0
    self.last_synced_percent = -1

    self.ui.menu:registerToMainMenu(self)
end

function GroupSync:addToMainMenu(menu_items)
    menu_items.group_sync = {
        text = _("Reading Group Progress"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("View group progress for this book"),
                callback = function()
                    self:fetchAndShowProgress()
                end,
            },
            {
                text = _("Push my progress now"),
                callback = function()
                    self:pushProgress(true)
                end,
            },
            {
                text = _("Auto-sync when on Wi-Fi"),
                checked_func = function()
                    return self.auto_sync
                end,
                callback = function()
                    self.auto_sync = not self.auto_sync
                    self.settings:saveSetting("auto_sync", self.auto_sync)
                    self.settings:flush()
                end,
            },
            {
                text_func = function()
                    local name = self.username ~= "" and self.username or _("Not set")
                    return _("Set reader name: ") .. name
                end,
                callback = function()
                    self:promptSetting("username", _("Your Reader Name"), self.username)
                end,
            },
            {
                text = _("Set Convex deployment URL"),
                callback = function()
                    self:promptSetting("convex_url", _("Convex .convex.site URL"), self.convex_url)
                end,
            },
            {
                text = _("Set group secret"),
                callback = function()
                    self:promptSetting("group_secret", _("Group Secret Header"), self.group_secret)
                end,
            },
        },
    }
end

function GroupSync:promptSetting(key, title, current_val)
    local dialog
    dialog = InputDialog:new{
        title = title,
        input = current_val,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local val = dialog:getInputText()
                        self[key] = val
                        self.settings:saveSetting(key, val)
                        self.settings:flush()
                        UIManager:close(dialog)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function GroupSync:getBookIdentifiers()
    local props = self.ui.doc_props or {}
    local title = props.display_title or props.title or "Unknown Book"
    -- Normalize title so different EPUB files of the same book match
    local key = title:lower():gsub("[^%w]", "")
    return key, title
end

function GroupSync:getCurrentReadingStats()
    local percent = 0
    if self.ui.paging then
        local total = self.document:getPageCount()
        local curr = self.state.page or 1
        percent = total > 0 and (curr / total) or 0
        return percent, curr, total
    elseif self.ui.rolling then
        percent = self.ui.rolling:getProgress() or 0
        return percent, nil, nil
    end
    return percent, nil, nil
end

function GroupSync:urlEncode(str)
    return (str:gsub("([^%w%-_%.~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

function GroupSync:pushProgress(interactive)
    if self.username == "" then
        if interactive then
            UIManager:show(InfoMessage:new{ text = _("Set your reader name in Reading Group Progress settings first.") })
        end
        return
    end

    local bookKey, bookTitle = self:getBookIdentifiers()
    local percent, page, totalPages = self:getCurrentReadingStats()
    local rounded_percent = math.floor(percent * 1000) / 1000

    local payload = json.encode({
        bookKey = bookKey,
        bookTitle = bookTitle,
        user = self.username,
        percent = rounded_percent,
        page = page,
        totalPages = totalPages,
    })

    local doRequest = function()
        local response_body = {}
        socketutil:set_timeout(5, 10)
        local _, code = https.request{
            url = self.convex_url .. "/sync",
            method = "POST",
            headers = {
                ["Content-Type"] = "application/json",
                ["Content-Length"] = tostring(#payload),
                ["x-group-secret"] = self.group_secret,
            },
            source = ltn12.source.string(payload),
            sink = ltn12.sink.table(response_body),
        }
        socketutil:reset_timeout()

        if code == 200 then
            self.last_sync_time = os.time()
            self.last_synced_percent = rounded_percent
        end

        if interactive then
            if code == 200 then
                UIManager:show(InfoMessage:new{
                    text = string.format(_("Synced %.1f%% for %s"), percent * 100, self.username),
                    timeout = 2,
                })
            else
                UIManager:show(InfoMessage:new{
                    text = _("Sync failed (HTTP ") .. tostring(code) .. ")",
                })
            end
        end
    end

    if interactive then
        NetworkMgr:runWhenOnline(doRequest)
    elseif self.auto_sync and NetworkMgr:isConnected() then
        doRequest()
    end
end

function GroupSync:maybeAutoSync(force_now)
    if not self.auto_sync or not NetworkMgr:isConnected() then
        return
    end

    local percent = self:getCurrentReadingStats()
    local rounded_percent = math.floor(percent * 1000) / 1000
    if rounded_percent == self.last_synced_percent then
        return
    end

    local now = os.time()
    if force_now or (now - self.last_sync_time) >= AUTO_SYNC_COOLDOWN_SEC then
        self:pushProgress(false)
    end
end

function GroupSync:fetchAndShowProgress()
    local bookKey, bookTitle = self:getBookIdentifiers()

    NetworkMgr:runWhenOnline(function()
        local response_body = {}
        socketutil:set_timeout(5, 10)
        local _, code = https.request{
            url = self.convex_url .. "/sync?bookKey=" .. self:urlEncode(bookKey),
            method = "GET",
            headers = {
                ["x-group-secret"] = self.group_secret,
            },
            sink = ltn12.sink.table(response_body),
        }
        socketutil:reset_timeout()

        if code ~= 200 then
            UIManager:show(InfoMessage:new{
                text = _("Could not fetch group progress (HTTP ") .. tostring(code) .. ")",
            })
            return
        end

        local ok, data = pcall(json.decode, table.concat(response_body))
        if not ok or not data or not data.readers then
            UIManager:show(InfoMessage:new{ text = _("Invalid response from server.") })
            return
        end

        if #data.readers == 0 then
            UIManager:show(InfoMessage:new{ text = _("No one has synced progress for this book yet.") })
            return
        end

        local lines = { bookTitle, "------------------------" }
        for _, r in ipairs(data.readers) do
            local pct = string.format("%.1f%%", (r.percent or 0) * 100)
            local page_str = (r.page and r.totalPages) and string.format(" (p. %d/%d)", r.page, r.totalPages) or ""
            table.insert(lines, string.format("%s: %s%s", r.user, pct, page_str))
        end

        UIManager:show(InfoMessage:new{
            text = table.concat(lines, "\n"),
        })
    end)
end

-- Event hooks for automatic background syncing whenever Wi-Fi is connected
function GroupSync:onNetworkConnected()
    self:maybeAutoSync(true)
end

function GroupSync:onPageUpdate()
    self:maybeAutoSync(false)
end

function GroupSync:onCloseDocument()
    self:maybeAutoSync(true)
end

function GroupSync:onSuspend()
    self:maybeAutoSync(true)
end

return GroupSync