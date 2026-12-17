local Updater = {}
Updater.__index = Updater

local REPO = "https://github.com/Magral/Microgen"
local RELEASES = "https://api.github.com/repos/Magral/Microgen/releases"

local function version(value)
    if type(value) ~= "string" then return end
    local major, minor, patch = value:match("^(%d+)%.(%d+)%.(%d+)$")
    if major then return {tonumber(major), tonumber(minor), tonumber(patch)} end
end

local function newer(a, b)
    for i = 1, 3 do
        if a[i] ~= b[i] then return a[i] > b[i] end
    end
    return false
end

function Updater.select(releases, installed)
    local current = version(installed)
    if type(releases) ~= "table" or not current then return end
    local best, newest
    for _, release in ipairs(releases) do
        local tag = type(release) == "table" and release.tag_name
        local label = type(tag) == "string" and tag:match("^defold%-(%d+%.%d+%.%d+)$")
        local candidate = version(label)
        if candidate and release.draft == false and release.prerelease == false
            and newer(candidate, current) then
            if not newest or newer(candidate, newest) then newest = candidate end
        end
        if candidate and release.draft == false and release.prerelease == false
            and newer(candidate, current) and (not best or newer(candidate, best.version))
            and type(release.assets) == "table" then
            local name = "Microgen-Defold-" .. label .. ".apk"
            local url = REPO .. "/releases/download/" .. tag .. "/" .. name
            for _, asset in ipairs(release.assets) do
                if type(asset) == "table" and asset.name == name and asset.browser_download_url == url
                    and type(asset.id) == "number" and asset.id > 0 and asset.id == math.floor(asset.id)
                    and type(asset.digest) == "string" and type(asset.size) == "number"
                    and asset.size == math.floor(asset.size) and asset.size > 0 and asset.size <= 150 * 1024 * 1024 then
                    local sha = asset.digest:match("^sha256:([a-f0-9]+)$")
                    if sha and #sha == 64 then
                        best = {version = candidate, label = label, asset_id = asset.id,
                            sha = sha, size = asset.size, url = url}
                        break
                    end
                end
            end
        end
    end
    return best, newest ~= nil and (best == nil or newer(newest, best.version))
end

-- Из тела GitHub Release берём только собственный раздел версии, без
-- исторических разделов и разметки. Не исполняем содержимое и ссылки.
local function compact(value,limit)
    value=value:gsub("%[([^%]]+)%]%([^%)]+%)","%1"):gsub("[*`#]",""):gsub("%s+"," "):match("^%s*(.-)%s*$")
    local count,stop=0,0
    for first,char in value:gmatch("()([%z\1-\127\194-\244][\128-\191]*)") do
        count=count+1
        if count>limit then return value:sub(1,stop).."…" end
        stop=first+#char-1
    end
    return value
end

function Updater.release_notes(releases)
    local notes={}
    for _,release in ipairs(releases or {}) do
        local tag=type(release)=="table" and release.tag_name
        local label=type(tag)=="string" and tag:match("^defold%-(%d+%.%d+%.%d+)$")
        if label and release.draft==false and release.prerelease==false and type(release.body)=="string" then
            local title,body
            for line in release.body:sub(1,8192):gmatch("[^\r\n]+") do
                if line:match("^%s*%-%-%-") then break end
                if line:match("^#+%s") then
                    if title or body then break end
                    title=line:gsub("^#+%s*",""):gsub("^Микроген%s+[%d.]+%s*—%s*","")
                elseif line:match("^%s*[-*]%s+") then
                    local part=line:gsub("^%s*[-*]%s+","")
                    body=body and (body.." "..part) or part
                    if #body>=150 then break end
                elseif not body and not line:match("^%s*$") then body=line end
            end
            if body and #body>0 then
                notes[#notes+1]={version=label,title=compact(title or "Обновление",44),body=compact(body,152)}
            end
        end
    end
    return notes
end

function Updater.merge_notes(remote,fallback)
    local notes,seen={},{}
    for _,list in ipairs({remote or {},fallback or {}}) do
        for _,note in ipairs(list) do
            if version(note.version) and not seen[note.version] then
                notes[#notes+1]=note;seen[note.version]=true
            end
        end
    end
    table.sort(notes,function(a,b) return newer(version(a.version),version(b.version)) end)
    while #notes>3 do table.remove(notes) end
    return notes
end

function Updater.new(installed, native, automatic, changed)
    return setmetatable({installed=installed, native=native, automatic=automatic, changed=changed,
        state="idle", timer=12}, Updater)
end

function Updater:set(state)
    self.state = state
    self.changed()
end

function Updater:check()
    if self.state == "checking" or self.state == "downloading" or self.state == "verifying" or self.state == "ready" then return end
    self.timer = 5 * 60
    self.asset, self.needs_permission, self.offered = nil, false, false
    self.failure_code = nil
    self:set("checking")
    local headers = {
        Accept="application/vnd.github+json",
        ["User-Agent"]="Microgen-Defold/" .. self.installed,
        ["Cache-Control"]="no-cache",
    }
    local options = {timeout=20, ignore_cache=true}
    local nonce = tostring(os.time())

    local function accept(asset)
        self.asset = asset
        if not self.native then self:set("desktop"); return end
        if self.native.download(asset.asset_id, asset.url, asset.sha, asset.size) then
            self:set("downloading")
        else
            self:set("download_error")
        end
    end

    local function decode(result)
        if result.status ~= 200 then return end
        local ok, data = pcall(json.decode, result.response or "")
        if ok and type(data) == "table" then return data end
    end

    local request = self.request or http.request
    request(RELEASES .. "/latest?t=" .. nonce, "GET", function(_, _, result)
        local latest = decode(result)
        if latest then self.notes=Updater.merge_notes(Updater.release_notes({latest}),self.notes) end
        local asset = Updater.select(latest and {latest}, self.installed)
        if asset then return accept(asset) end

        request(RELEASES .. "?per_page=50&t=" .. nonce, "GET", function(_, _, listing)
            local releases = decode(listing)
            if not releases then self:set("error"); return end
            if type(releases[1]) ~= "table" then self:set("error"); return end
            if latest then releases[#releases+1] = latest end
            self.notes=Updater.merge_notes(Updater.release_notes(releases),self.notes)
            local fallback, newer_incomplete = Updater.select(releases, self.installed)
            if fallback and not newer_incomplete then
                accept(fallback)
            elseif newer_incomplete then
                self:set("incomplete")
            else
                self:set("current")
            end
        end, headers, nil, options)
    end, headers, nil, options)
end

function Updater:install()
    if self.state ~= "ready" or not self.native then return end
    -- Ручной запуск также отменяет автоматическое предложение этого APK.
    self.offered = true
    local result = self.native.install()
    if result == 3 then self.needs_permission = true; self.changed()
    elseif result == 2 then self.needs_permission = false; self.changed()
    else
        self.timer = 5 * 60
        self.needs_permission = false
        self:set("install_error")
    end
end

function Updater:step(dt, safe)
    self.timer = self.timer - dt
    if self.automatic and self.timer <= 0 then self:check() end
    if self.state == "downloading" or self.state == "ready" then
        local status = self.native.status()
        if status < 0 then
            self.timer = 5 * 60
            self.failure_code = status
            self:set(self.state == "ready" and "install_error" or "download_error")
        elseif status == 2 and self.state == "downloading" then
            self.offered = false
            self:set("ready")
        end
    end
    if self.state == "ready" and safe and not self.offered then
        self:install()
    end
end

return Updater
