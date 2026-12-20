local COOLDOWN  = 2500
local MAX_RANGE = 20.0
local lastHit = {}

RegisterNetEvent('somethingtuff:hit', function(target)
    local src = source
    target = tonumber(target)
    if not target or target == src or not GetPlayerName(target) then return end

    local now = GetGameTimer()
    if lastHit[src] and now - lastHit[src] < COOLDOWN then return end

    local a, b = GetPlayerPed(src), GetPlayerPed(target)
    if a == 0 or b == 0 or GetPlayerRoutingBucket(src) ~= GetPlayerRoutingBucket(target) then return end
    if #(GetEntityCoords(a) - GetEntityCoords(b)) > MAX_RANGE then return end

    lastHit[src] = now
    TriggerClientEvent('somethingtuff:flinch', target)
end)

AddEventHandler('playerDropped', function()
    lastHit[source] = nil
end)
