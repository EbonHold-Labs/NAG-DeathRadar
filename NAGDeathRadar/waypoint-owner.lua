-- Internal ownership of the single native user waypoint used by opt-in sampling.
-- Construction and status are local; a lease is acquired only by Select.
-- License: CC BY-NC 4.0
local _,ns=...
local function public(v)
    local ok,secret=pcall(ns.IsSecret,v)
    return ok and not secret
end
local function number(x,lo,hi)
    return public(x) and type(x)=='number' and x==x and x>=lo and x<=hi
end
local function read(fn,...)
    if type(fn)~='function' then error('API unavailable') end
    local ok,a,b=pcall(fn,...)
    if not ok then error(public(a) and type(a)=='string' and a or 'API call failed',0) end
    if not public(a) or not public(b) then error('API unreadable') end
    return a,b
end
local function same(a,b)
    -- Native waypoint coordinates can be rounded to float32 by the client.
    return a and b and a.map==b.map and math.abs(a.x-b.x)<1e-6 and math.abs(a.y-b.y)<1e-6
end
local function snapshot()
    local M,T=_G.C_Map,_G.C_SuperTrack
    if type(M)~='table' or type(T)~='table' then error('Navigation unavailable') end
    local point=read(M.GetUserWaypoint)
    local p
    if point then
        local xy=point.position
        if not public(xy) or type(xy)~='table' or not number(point.uiMapID,1,1e7)
            or not number(xy.x,0,1) or not number(xy.y,0,1) then error('Waypoint unreadable') end
        p={map=point.uiMapID,x=xy.x,y=xy.y}
    end
    local quest,user,kind=read(T.GetSuperTrackedQuestID),read(T.IsSuperTrackingUserWaypoint),read(T.GetHighestPrioritySuperTrackingType)
    -- Forever returns nil when no quest is tracked (for example on a new character).
    if quest==nil then quest=0 end
    if not number(quest,0,1e9) or type(user)~='boolean' or (kind~=nil and not number(kind,0,100)) then error('Tracking unreadable') end
    return {point=p,quest=quest,user=user,kind=kind}
end
local function waypointKind(s) return s.kind==nil or s.kind==0 or s.kind==1 end
ns.WaypointOwner={}
function ns.WaypointOwner.New()
    local owner={}
    local backup,ours,ownedQuest,selecting,restoreTarget,restoreQuest
    local restorePoll,restoreError,change
    local function owned(s)
        return backup and same(s.point,ours) and s.user and s.kind==1 and s.quest==ownedQuest
    end
    local function check(s)
        if owned(s) then return true end
        change=('quest %s -> %s, waypoint %s, user %s, type %s'):format(
            tostring(ownedQuest),tostring(s.quest),same(s.point,ours) and 'ours' or 'changed',
            tostring(s.user),tostring(s.kind))
        return false,change
    end
    function owner:Check()
        if not ours then return true end
        return check(snapshot())
    end
    function owner:Select(map,x,y)
        if not backup then
            local s=snapshot()
            if s.point or s.user or (s.kind~=nil and s.kind~=0) then return false,'waypoint_busy' end
            if read(C_Map.CanSetUserWaypointOnMap,map)~=true then return false,'unavailable' end
            if type(_G.UiMapPoint)~='table' or type(UiMapPoint.CreateFromCoordinates)~='function'
                or type(_G.C_Navigation)~='table' then return false,'unavailable' end
            backup=s
        end
        local ok,detail=self:Check()
        if not ok then return false,'navigation_changed',detail end
        -- A rejected replacement can leave the last anchor in place. A setter
        -- that throws after writing can instead leave the requested point.
        local point=UiMapPoint.CreateFromCoordinates(map,x,y)
        selecting={map=map,x=x,y=y}
        local previousQuest=ours and ownedQuest or backup.quest
        if read(C_Map.SetUserWaypoint,point)~=true then error('Waypoint rejected') end
        -- A successful map setter is not proof of ownership. Another addon
        -- can change the point or tracked quest before tracking is enabled.
        -- Never enable tracking (which can clear a quest) until read-back
        -- confirms our requested point and attributable navigation state.
        local s=snapshot()
        if not same(s.point,selecting) or not waypointKind(s)
            or (s.quest~=0 and s.quest~=previousQuest) then
            change=('quest %s -> %s, waypoint %s, user %s, type %s'):format(
                tostring(previousQuest),tostring(s.quest),same(s.point,selecting) and 'ours' or 'changed',
                tostring(s.user),tostring(s.kind))
            return false,'navigation_changed',change
        end
        ours=selecting
        read(C_SuperTrack.SetSuperTrackedUserWaypoint,true)
        s=snapshot();selecting=nil
        -- Forever clears the quest when switching to waypoint tracking. Remember
        -- that state separately from the quest to restore when sampling stops.
        if s.quest==0 or s.quest==backup.quest then ownedQuest=s.quest end
        ok,detail=check(s)
        if not ok then return false,'navigation_changed',detail end
        return true
    end
    local function release()
        if not backup then return true end
        if ns.InCombat() then error('Restore deferred until out of combat') end
        local s=snapshot()
        -- Never replace an external waypoint or restore an old quest over a new one.
        if same(s.point,ours) or same(s.point,selecting) then
            -- A setter can throw after writing the point or clearing the quest.
            -- Only the original quest or its empty state is an attributable change.
            restoreTarget=owned(s) or (selecting and waypointKind(s)
                and (s.quest==0 or s.quest==backup.quest))
            restoreQuest=s.quest
            read(C_Map.ClearUserWaypoint)
            s=snapshot()
            if s.point then error('Waypoint restore incomplete') end
        end
        if restoreTarget and not s.point and s.quest==restoreQuest and waypointKind(s) then
            if backup.quest>0 then read(C_SuperTrack.SetSuperTrackedQuestID,backup.quest)
            else read(C_SuperTrack.SetSuperTrackedUserWaypoint,false) end
            local restored=snapshot()
            if restored.user or restored.quest~=backup.quest then error('Tracking restore incomplete') end
        end
        backup,ours,restoreTarget,restoreQuest,ownedQuest,selecting=nil,nil,nil,nil,nil,nil
        return true
    end
    local function tryRelease()
        local ok,why=pcall(release)
        restorePoll=not ok and .25 or nil
        restoreError=not ok and tostring(why) or nil
        return ok
    end
    function owner:Release(immediate)
        if not backup then return true end
        if restorePoll and not immediate then return false end
        return tryRelease()
    end
    function owner:Update(dt)
        if not restorePoll or ns.InCombat() then return false end
        restorePoll=math.max(0,restorePoll-dt)
        if restorePoll==0 then return tryRelease() end
        return false
    end
    function owner:Status()
        return {borrowed=backup~=nil,restoreError=restoreError,change=change}
    end
    return owner
end
