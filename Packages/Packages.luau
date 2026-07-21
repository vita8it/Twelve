local _ENV = (getgenv or getrenv or getfenv)()

local Updater = {}
Updater.__index = Updater

local HttpService = game:GetService("HttpService")

local OWNER = "vita8it"
local REPOSITORY = "Twelve"
local GITHUB_API = "https://api.github.com/%s"
local RAW_GITHUB = "https://raw.githubusercontent.com/%s/%s/%s"

function Updater.new(Config)
    Config = Config or {}

    local self = setmetatable({}, Updater)

    self.Owner = Config.Owner or OWNER
    self.Repository = Config.Repository or REPOSITORY
    self.Branch = Config.Branch or "main"
    self.BasePath = Config.BasePath or "Packages"
    self.Manifest = {}
    self.Tree = {}
    self.FailedDownloads = {}
    self.Cache = {}

    return self
end

function Updater:RequestTree()
    _ENV.LOAD_STATUS = "Requesting Git Trees..."

    local Endpoint = string.format("repos/%s/%s/git/trees/%s", self.Owner, self.Repository, self.Branch)

    local Url = GITHUB_API:format(Endpoint) .. "?recursive=1"

    local Success, Response = pcall(function()
        return game:HttpGet(Url)
    end)

    if not Success then
        error("Failed to request Git tree: " .. Response)
    end

    local Decoded = HttpService:JSONDecode(Response)

    if not Decoded.tree then
        error("Invalid tree response from GitHub API")
    end

    self.Tree = Decoded.tree
    _ENV.LOAD_STATUS = string.format("Found %d items in tree", #Decoded.tree)

    return self.Tree
end

function Updater:LoadManifest()
    _ENV.LOAD_STATUS = "Loading Manifest.json..."

    local ManifestPath = self.BasePath .. "/Manifest.json"

    if readfile then
        local Success, Content = pcall(function()
            return readfile(ManifestPath)
        end)

        if Success and Content then
            self.Manifest = HttpService:JSONDecode(Content)
            _ENV.LOAD_STATUS = "Manifest loaded successfully"
            return self.Manifest
        end
    end

    _ENV.LOAD_STATUS = "No existing manifest found (first sync)"
    self.Manifest = {
        files = {},
        version = 1
    }

    return self.Manifest
end

function Updater:SaveManifest()
    _ENV.LOAD_STATUS = "Saving Manifest.json..."

    if not writefile then
        _ENV.LOAD_STATUS = "writefile not available, skipping save"
        return
    end

    local ManifestPath = self.BasePath .. "/Manifest.json"
    local JsonContent = HttpService:JSONEncode(self.Manifest)

    pcall(function()
        writefile(ManifestPath, JsonContent)
    end)

    _ENV.LOAD_STATUS = "Manifest saved"
end

function Updater:CreateFolders(FilePath)
    if not makefolder then
        return
    end

    local Folders = {}
    local Path = ""

    for Folder in FilePath:gmatch("([^/\\]+)[/\\]") do
        Path = Path .. Folder .. "/"
        table.insert(Folders, Path)
    end

    for Index = 1, #Folders do
        local Folder = Folders[Index]
        pcall(function()
            makefolder(Folder)
        end)
    end
end

function Updater:CompareSHA(OldSHA, NewSHA)
    if not OldSHA then
        return true
    end

    return OldSHA ~= NewSHA
end

function Updater:DownloadFile(FilePath, SHA)
    _ENV.LOAD_STATUS = "Downloading: " .. FilePath

    local Url = RAW_GITHUB:format(self.Owner, self.Repository, self.Branch)
    Url = Url .. "/" .. FilePath

    local Success, Content = pcall(function()
        return game:HttpGet(Url)
    end)

    if not Success then
        table.insert(self.FailedDownloads, {
            Path = FilePath,
            SHA = SHA,
            Error = Content
        })
        return false
    end

    if writefile then
        pcall(function()
            self:CreateFolders(FilePath)
            writefile(FilePath, Content)
        end)
    end

    return true
end

function Updater:RemoveDeletedFiles()
    _ENV.LOAD_STATUS = "Checking for deleted files..."

    if not self.Manifest.files then
        return
    end

    local CurrentFiles = {}
    local TreeLength = #self.Tree

    for Index = 1, TreeLength do
        local Item = self.Tree[Index]

        if Item.type == "blob" then
            CurrentFiles[Item.path] = true
        end
    end

    local Deleted = 0

    for FilePath, _ in pairs(self.Manifest.files) do
        if FilePath ~= "Manifest.json" and not CurrentFiles[FilePath] then
            _ENV.LOAD_STATUS = "Deleting: " .. FilePath

            if delfile then
                pcall(function()
                    delfile(FilePath)
                end)
            end

            self.Manifest.files[FilePath] = nil
            Deleted = Deleted + 1
        end
    end

    _ENV.LOAD_STATUS = string.format("Removed %d deleted files", Deleted)
end

function Updater:Retry(MaxAttempts)
    MaxAttempts = MaxAttempts or 3

    if #self.FailedDownloads == 0 then
        return true
    end

    for Attempt = 1, MaxAttempts do
        _ENV.LOAD_STATUS = string.format("Retry attempt %d/%d...", Attempt, MaxAttempts)

        local StillFailed = {}
        local FailedLength = #self.FailedDownloads

        for Index = 1, FailedLength do
            local Failed = self.FailedDownloads[Index]

            if not self:DownloadFile(Failed.Path, Failed.SHA) then
                table.insert(StillFailed, Failed)
            end
        end

        self.FailedDownloads = StillFailed

        if #self.FailedDownloads == 0 then
            _ENV.LOAD_STATUS = "All retries succeeded"
            return true
        end

        wait(1)
    end

    _ENV.LOAD_STATUS = string.format("Retry failed: %d files", #self.FailedDownloads)
    return false
end

function Updater:Sync(Options)
    Options = Options or {}

    _ENV.LOAD_STATUS = "Sync started"

    local Success, Error = pcall(function()
        self:RequestTree()
    end)

    if not Success then
        _ENV.LOAD_STATUS = "ERROR: Failed to request trees - " .. tostring(Error)
        return false
    end

    self:LoadManifest()

    _ENV.LOAD_STATUS = "Comparing SHA..."
    local FilesToDownload = {}
    local TreeLength = #self.Tree

    for Index = 1, TreeLength do
        local Item = self.Tree[Index]

        if Item.type == "blob" and Item.path ~= "Manifest.json" then
            local OldSHA = self.Manifest.files and self.Manifest.files[Item.path]

            if self:CompareSHA(OldSHA, Item.sha) then
                table.insert(FilesToDownload, Item)
            end
        end
    end

    _ENV.LOAD_STATUS = string.format("Found %d files to update", #FilesToDownload)

    local DownloadLength = #FilesToDownload

    for Index = 1, DownloadLength do
        local Item = FilesToDownload[Index]

        self:DownloadFile(Item.path, Item.sha)

        if not self.Manifest.files then
            self.Manifest.files = {}
        end

        self.Manifest.files[Item.path] = Item.sha
    end

    if #self.FailedDownloads > 0 then
        self:Retry(Options.MaxRetries or 3)
    end

    self:RemoveDeletedFiles()

    self.Manifest.version = (self.Manifest.version or 0) + 1
    self.Manifest.lastSync = os.time()
    self:SaveManifest()

    _ENV.LOAD_STATUS = "Sync completed successfully"

    return true, #FilesToDownload
end

return Updater
