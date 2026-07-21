local _ENV = ...
local Connections = {}

local Cache = _ENV.Connections or {} do
    _ENV.Connections = Cache

    for i = 1, #Cache do
        Cache[i]:Disconnect()
    end

    table.clear(Cache)
end

function Connections.Connect(Instance, Callback)
    local Connection = Instance:Connect(Callback)
    table.insert(Cache, Connection) do
        return Connection
    end
end

return Connections
