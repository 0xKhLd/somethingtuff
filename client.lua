local DICT       = 'flint_tuff@anim'
local IDLE       = 'move_m@generic'
local HAND_BONE  = 28422
local CHEST_BONE = 24818

local NPC_DISTANCE = 7.0
local MAX_RANGE    = 15.0
local CAMERA_ANGLE = 15.0
local BODY_ANGLE   = 35.0
local OUT_TURNS    = 2
local RETURN_TURNS = 3
local THROW_ARC    = 0.15
local RETURN_SIDE  = 1.4
local RETURN_UP    = 0.6

local ANIM = {
    frames  = 168,
    turn    = 70,
    release = 90,
    hit     = 102,
    catch   = 128,
    hitTime = 1533,

    attachPos = vector3(0.1214, 0.0421, -0.0037), attachRot = vector3(-81.47, -17.72, -21.07),
    catchRot  = vector3(0.0, -12.0, 90.0),
}

local BLOCKED = { 23, 24, 25, 37, 44, 140, 141, 142, 257, 263, 264 }

local scene
local starting = false

local function notify(msg)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(msg)
    EndTextCommandThefeedPostTicker(false, false)
end

local function help(msg)
    BeginTextCommandDisplayHelp('STRING')
    AddTextComponentSubstringPlayerName(msg)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

local function waitFor(check, timeout)
    local deadline = GetGameTimer() + timeout
    while not check() do
        if GetGameTimer() > deadline then return false end
        Wait(10)
    end
    return true
end

local function loadModel(name)
    local hash = joaat(name)
    if not IsModelInCdimage(hash) then return nil end
    RequestModel(hash)
    if waitFor(function() return HasModelLoaded(hash) end, 5000) then return hash end
end

local function loadDict(dict)
    if not DoesAnimDictExist(dict) then return false end
    RequestAnimDict(dict)
    return waitFor(function() return HasAnimDictLoaded(dict) end, 5000)
end

local function mix(a, b, t) return a + (b - a) * t end
local function angleDiff(from, to) return (to - from + 180.0) % 360.0 - 180.0 end
local function yawTo(a, b) return math.deg(math.atan(-(b.x - a.x), b.y - a.y)) end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end

local function playing(ped, clip) return IsEntityPlayingAnim(ped, DICT, clip, 3) end

local function stopScene()
    local s = scene
    if not s then return end
    scene = nil

    if DoesEntityExist(s.gun) then DeleteEntity(s.gun) end
    if s.npc and DoesEntityExist(s.npc) then DeleteEntity(s.npc) end
    if DoesEntityExist(s.ped) then
        for _, clip in ipairs({ 'trick', 'trick_upper', 'carry' }) do
            StopAnimTask(s.ped, DICT, clip, 4.0)
        end
    end
    RemoveAnimDict(DICT)
    RemoveAnimDict(IDLE)
    LocalPlayer.state.invBusy = false
end

local function sceneValid(s)
    return scene == s
        and PlayerPedId() == s.ped
        and not IsPedDeadOrDying(s.ped, true)
        and not LocalPlayer.state.isDead
        and not IsPedInAnyVehicle(s.ped, true)
        and DoesEntityExist(s.gun)
end

local function chestOf(ped) return GetPedBoneCoords(ped, CHEST_BONE, 0.0, 0.0, 0.0) end

local function cameraForward()
    local r = GetGameplayCamRot(2)
    local x, z = math.rad(r.x), math.rad(r.z)
    return vector3(-math.sin(z) * math.cos(x), math.cos(z) * math.cos(x), math.sin(x))
end

local function canTarget(s, ped)
    return ped and ped ~= s.ped and DoesEntityExist(ped)
        and IsPedHuman(ped)
        and not IsPedDeadOrDying(ped, true)
        and not IsPedInAnyVehicle(ped, true)
        and IsEntityVisible(ped)
        and #(GetEntityCoords(ped) - GetEntityCoords(s.ped)) <= MAX_RANGE
end

local function findTarget(s)
    local cam, camDir = GetGameplayCamCoord(), cameraForward()
    local me, myDir = GetEntityCoords(s.ped), GetEntityForwardVector(s.ped)
    local camMin, bodyMin = math.cos(math.rad(CAMERA_ANGLE)), math.cos(math.rad(BODY_ANGLE))
    local byCam, camBest, byBody, bodyBest = nil, camMin, nil, bodyMin

    for _, ped in ipairs(GetGamePool('CPed')) do
        if canTarget(s, ped) then
            local chest = chestOf(ped)
            local toCam, toMe = chest - cam, chest - me
            local c = dot(toCam, camDir) / math.max(#toCam, 0.01)
            local b = dot(toMe, myDir) / math.max(#toMe, 0.01)
            if (c > camBest or (not byCam and b > bodyBest)) and HasEntityClearLosToEntity(s.ped, ped, 17) then
                if c > camBest then byCam, camBest = ped, c end
                if b > bodyBest then byBody, bodyBest = ped, b end
            end
        end
    end
    return byCam or byBody
end

local function aimPoint(s)
    local cam, dir = GetGameplayCamCoord(), cameraForward()
    local reach = #(cam - GetEntityCoords(s.ped)) + NPC_DISTANCE
    local to = cam + dir * reach
    local ray = StartExpensiveSynchronousShapeTestLosProbe(cam.x, cam.y, cam.z, to.x, to.y, to.z, 1 | 16, s.ped, 4)
    local _, hit, coords = GetShapeTestResult(ray)
    if hit == 1 or hit == true then return coords end
    return to
end

local function targetPos(s)
    if s.target and DoesEntityExist(s.target) then s.aim = chestOf(s.target) end
    return s.aim
end

local function drawMarker(ped)
    local p = GetPedBoneCoords(ped, 31086, 0.0, 0.0, 0.0)
    DrawMarker(2, p.x, p.y, p.z + 0.42, 0.0, 0.0, 0.0, 180.0, 0.0, 0.0,
        0.14, 0.14, 0.14, 255, 90, 30, 200, false, true, 2, false, nil, nil, false)
end

local function holdGun(s)
    local p, r = ANIM.attachPos, ANIM.attachRot
    FreezeEntityPosition(s.gun, false)
    AttachEntityToEntity(s.gun, s.ped, GetPedBoneIndex(s.ped, HAND_BONE),
        p.x, p.y, p.z, r.x, r.y, r.z, false, false, false, false, 2, true)
    s.held = true
end

local function releaseGun(s)
    s.fromPos, s.fromRot = GetEntityCoords(s.gun), GetEntityRotation(s.gun, 2)
    DetachEntity(s.gun, false, false)
    SetEntityCollision(s.gun, false, false)
    FreezeEntityPosition(s.gun, true)
    s.held = false
end

local function gunInHand(s)
    local p = ANIM.attachPos
    return GetPedBoneCoords(s.ped, HAND_BONE, p.x, p.y, p.z)
end

local function placeGun(s, pos, rx, ry, rz)
    SetEntityCoordsNoOffset(s.gun, pos.x, pos.y, pos.z, false, false, false)
    SetEntityRotation(s.gun, rx, ry, rz, 2, true)
end

local function flyOut(s, t)
    local a, b, from = s.fromPos, targetPos(s), s.fromRot
    s.flyYaw = yawTo(a, b) + 90.0
    local pos = mix(a, b, t) + vector3(0.0, 0.0, 4.0 * t * (1.0 - t) * THROW_ARC)
    placeGun(s, pos, mix(from.x, 0.0, t), from.y + 360.0 * OUT_TURNS * t,
        from.z + angleDiff(from.z, s.flyYaw) * t)
end

local function flyBack(s, t)
    local a, c = s.hitPos, gunInHand(s)
    local yaw = math.rad(yawTo(c, a))
    local right = vector3(math.cos(yaw), math.sin(yaw), 0.0)
    local b = mix(a, c, 0.5) + right * (RETURN_SIDE * 2.0) + vector3(0.0, 0.0, RETURN_UP * 2.0)

    local y0 = s.fromRot.y
    local y1 = y0 + angleDiff(y0, ANIM.catchRot.y) - 360.0 * RETURN_TURNS
    local z1 = GetEntityHeading(s.ped) + ANIM.catchRot.z
    placeGun(s, mix(mix(a, b, t), mix(b, c, t), t),
        mix(0.0, ANIM.catchRot.x, t), mix(y0, y1, t), s.flyYaw + angleDiff(s.flyYaw, z1) * t)
end

local function playCarry(s)
    TaskPlayAnim(s.ped, DICT, 'carry', 4.0, -4.0, -1, 49, 0.0, false, false, false)
end

local function playNpcIdle(s, blendIn)
    TaskPlayAnim(s.npc, IDLE, 'idle', blendIn, -4.0, -1, 1, 0.0, false, false, false)
end

local function flinch(ped)
    local full = GetEntitySpeed(ped) < 0.3
    TaskPlayAnim(ped, DICT, 'hit', 16.0, -4.0, ANIM.hitTime, full and 0 or 48, 0.0, false, false, false)
end

local function hitTarget(s)
    local ped = s.target
    if not ped or not DoesEntityExist(ped) then return end
    if IsPedAPlayer(ped) then
        TriggerServerEvent('somethingtuff:hit', GetPlayerServerId(NetworkGetPlayerIndexFromPed(ped)))
        return
    end
    CreateThread(function()
        if NetworkGetEntityIsNetworked(ped) and not NetworkHasControlOfEntity(ped) then
            NetworkRequestControlOfEntity(ped)
            if not waitFor(function()
                return not DoesEntityExist(ped) or NetworkHasControlOfEntity(ped)
            end, 400) then return end
            if not DoesEntityExist(ped) then return end
        end
        flinch(ped)
        if ped == s.npc then
            Wait(ANIM.hitTime - 150)
            if scene == s and DoesEntityExist(ped) then playNpcIdle(s, 4.0) end
        end
    end)
end

local function wantsToMove()
    return math.abs(GetControlNormal(0, 30)) > 0.2 or math.abs(GetControlNormal(0, 31)) > 0.2
        or IsControlJustPressed(0, 22)
end

local function doTrick(s)
    local ped = s.ped
    if IsPedRagdoll(ped) or IsPedFalling(ped) or IsPedSwimming(ped) or IsPedClimbing(ped) then return end

    local clip
    local function play(name, phase)
        TaskPlayAnim(ped, DICT, name, 8.0, -8.0, -1, name == 'trick' and 2 or 50, phase, false, false, false)
        local old = clip
        clip = name
        local started = waitFor(function() return not sceneValid(s) or playing(ped, name) end, 1000)
        if old then StopAnimTask(ped, DICT, old, 4.0) end
        return started
    end

    if not play((wantsToMove() or GetEntitySpeed(ped) > 0.5) and 'trick_upper' or 'trick', 0.0) then
        return playCarry(s)
    end

    s.busy, s.target, s.aim, s.hitPos = true, nil, nil, nil
    while sceneValid(s) do
        if not playing(ped, clip) then break end
        local phase = GetEntityAnimCurrentTime(ped, DICT, clip)
        local frame = phase * ANIM.frames
        if frame >= ANIM.frames - 1.5 then break end

        if clip == 'trick' and wantsToMove() then
            if not play('trick_upper', phase) then break end
        end

        if frame < ANIM.turn then
            s.target = s.looking
        elseif frame < ANIM.release then
            if not s.aim then
                s.target = canTarget(s, s.looking) and s.looking or nil
                s.aim = s.target and chestOf(s.target) or aimPoint(s)
            end
            local heading = GetEntityHeading(ped)
            local diff = angleDiff(heading, yawTo(GetEntityCoords(ped), targetPos(s)))
            SetEntityHeading(ped, heading + diff * math.min(1.0, GetFrameTime() * 10.0))
        end

        if frame >= ANIM.release and frame < ANIM.catch then
            s.aim = s.aim or aimPoint(s)
            if s.held then releaseGun(s) end
            if frame < ANIM.hit then
                flyOut(s, (frame - ANIM.release) / (ANIM.hit - ANIM.release))
            else
                if not s.hitPos then
                    s.hitPos = targetPos(s)
                    s.flyYaw = s.flyYaw or yawTo(s.fromPos, s.hitPos) + 90.0
                    hitTarget(s)
                end
                flyBack(s, (frame - ANIM.hit) / (ANIM.catch - ANIM.hit))
            end
        elseif not s.held then
            holdGun(s)
        end
        Wait(0)
    end
    s.busy = false

    if not sceneValid(s) then return end
    if not s.held then holdGun(s) end
    playCarry(s)
    StopAnimTask(ped, DICT, clip, 4.0)
end

local function findNpcSpot(ped)
    local from = GetEntityCoords(ped)
    local spot = GetOffsetFromEntityInWorldCoords(ped, 0.0, NPC_DISTANCE, 0.0)
    local found, groundZ = GetGroundZFor_3dCoord(spot.x, spot.y, spot.z + 1.0, false)
    if not found or math.abs(groundZ - (from.z - 1.0)) > 1.0 then return nil end

    local ray = StartExpensiveSynchronousShapeTestLosProbe(
        from.x, from.y, from.z + 0.3, spot.x, spot.y, groundZ + 1.3, 287, ped, 4)
    local _, hit = GetShapeTestResult(ray)
    if hit == 1 or hit == true then return nil end
    return vector3(spot.x, spot.y, groundZ)
end

local function keepOwnership(entity)
    if NetworkGetEntityIsNetworked(entity) then
        SetNetworkIdCanMigrate(NetworkGetNetworkIdFromEntity(entity), false)
    end
end

local function spawnNpc(s)
    local model = loadModel(Config.NpcModel)
    local spot = model and findNpcSpot(s.ped)
    if not spot then return notify('No room for the NPC here, but you can still throw at anyone you look at.') end

    local npc = CreatePed(4, model, spot.x, spot.y, spot.z, GetEntityHeading(s.ped) + 180.0, true, false)
    SetModelAsNoLongerNeeded(model)
    if not DoesEntityExist(npc) then return end
    keepOwnership(npc)
    SetEntityInvincible(npc, true)
    SetBlockingOfNonTemporaryEvents(npc, true)
    FreezeEntityPosition(npc, true)
    s.npc = npc
    playNpcIdle(s, 8.0)
end

local function startScene()
    local ped = PlayerPedId()
    if IsPedInAnyVehicle(ped, true) or IsPedDeadOrDying(ped, true) or LocalPlayer.state.isDead
        or IsPedFalling(ped) or IsPedSwimming(ped) then
        return notify('You need to be standing on foot.')
    end
    if LocalPlayer.state.invBusy then return notify('You are busy right now.') end

    if not loadDict(DICT) then
        return notify('Animation not loaded. Run refresh, restart somethingtuff, then reconnect.')
    end
    local gunModel = loadModel(Config.GunModel)
    if not gunModel or not loadDict(IDLE) then return notify('Could not load the gun model.') end

    TriggerEvent('ox_inventory:disarm', true)
    SetCurrentPedWeapon(ped, `WEAPON_UNARMED`, true)
    LocalPlayer.state.invBusy = true

    local pos = GetEntityCoords(ped)
    local gun = CreateObject(gunModel, pos.x, pos.y, pos.z, true, true, false)
    SetModelAsNoLongerNeeded(gunModel)

    local s = { ped = ped, gun = gun }
    scene = s
    if not DoesEntityExist(gun) then
        stopScene()
        return notify('Could not create the gun.')
    end
    keepOwnership(gun)
    SetEntityCollision(gun, false, false)
    holdGun(s)
    playCarry(s)
    if Config.SpawnNpc then spawnNpc(s) end

    CreateThread(function()
        local nextSearch = 0
        while scene == s do
            for _, control in ipairs(BLOCKED) do DisableControlAction(0, control, true) end
            DisableControlAction(0, Config.KeyThrow, true)
            DisableControlAction(0, Config.KeyQuit, true)
            if IsDisabledControlJustPressed(0, Config.KeyQuit) or not sceneValid(s) then
                if scene == s then stopScene() end
                return
            end

            local now = GetGameTimer()
            if now >= nextSearch then
                nextSearch = now + 100
                s.looking = findTarget(s)
                if not s.busy and not playing(s.ped, 'carry') and not IsPedRagdoll(s.ped) then playCarry(s) end
            end
            if Config.ShowMarker then
                local shown = s.looking
                if s.busy and s.aim then shown = not s.hitPos and s.target or nil end
                if shown and DoesEntityExist(shown) then drawMarker(shown) end
            end
            Wait(0)
        end
    end)

    CreateThread(function()
        while scene == s do
            if not s.busy then
                help('~INPUT_PICKUP~ Spin and throw~n~~INPUT_CELLPHONE_CANCEL~ Stop')
                if not IsPauseMenuActive() and IsDisabledControlJustPressed(0, Config.KeyThrow) then
                    s.busy = true
                    doTrick(s)
                    s.busy = false
                end
            end
            Wait(0)
        end
    end)
end

RegisterCommand(Config.Command, function()
    if scene then return stopScene() end
    if starting then return end
    starting = true
    startScene()
    starting = false
end, false)

RegisterNetEvent('somethingtuff:flinch', function()
    local ped = PlayerPedId()
    if (scene and scene.busy) or IsPedDeadOrDying(ped, true) or LocalPlayer.state.isDead
        or IsPedInAnyVehicle(ped, true) or IsPedRagdoll(ped) then return end
    if not loadDict(DICT) then return end
    flinch(ped)
    if not scene then RemoveAnimDict(DICT) end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == GetCurrentResourceName() then stopScene() end
end)
