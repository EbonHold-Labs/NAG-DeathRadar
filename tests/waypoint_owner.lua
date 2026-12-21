-- The native navigation protocol is exercised without projection or rendering.
local count,failed=0,0
local function test(name,f)
    count=count+1;local ok,why=pcall(f)
    if not ok then failed=failed+1;io.write('FAIL '..name..': '..tostring(why)..'\n') end
end
local function boot(opts)
    opts=opts or {}
    local nav={quest=99411,user=false,calls={},writes=0,restores=0}
    local function call(name)nav.calls[#nav.calls+1]=name end
    _G.UiMapPoint={CreateFromCoordinates=function(map,x,y)
        call('CreateFromCoordinates');return {uiMapID=map,position={x=x,y=y}}
    end}
    _G.C_Map={
        GetUserWaypoint=function()call('GetUserWaypoint');return nav.point end,
        CanSetUserWaypointOnMap=function()call('CanSetUserWaypointOnMap');return nav.canSet~=false end,
        SetUserWaypoint=function(p)
            call('SetUserWaypoint');nav.point=p;nav.writes=nav.writes+1
            if nav.writeFail then error('Setter failed after writing') end
            return true
        end,
        ClearUserWaypoint=function()
            call('ClearUserWaypoint');nav.point=nil;nav.writes=nav.writes+1
            if nav.clearFail then error('Clear failed after writing') end
        end}
    _G.C_SuperTrack={
        GetSuperTrackedQuestID=function()call('GetSuperTrackedQuestID');return nav.quest end,
        IsSuperTrackingUserWaypoint=function()call('IsSuperTrackingUserWaypoint');return nav.user end,
        GetHighestPrioritySuperTrackingType=function()
            call('GetHighestPrioritySuperTrackingType');return nav.kind or (nav.user and 1 or 0)
        end,
        SetSuperTrackedUserWaypoint=function(on)
            call('SetSuperTrackedUserWaypoint');nav.user=on;nav.writes=nav.writes+1
            if on and not opts.retainQuest then nav.quest=nil end
            if on and nav.trackFail then error('Tracking failed after switching') end
        end,
        SetSuperTrackedQuestID=function(id)
            call('SetSuperTrackedQuestID');nav.restores=nav.restores+1
            if nav.restoreFail then error('Restore blocked') end
            nav.quest=id;nav.user=false;nav.writes=nav.writes+1
        end}
    _G.C_Navigation={}
    local ns={IsSecret=function()return false end,InCombat=function()return nav.combat==true end}
    assert(loadfile('NAGDeathRadar/waypoint-owner.lua'))('NAGDeathRadar',ns)
    return ns.WaypointOwner.New(),nav
end
local function point(x,y)return UiMapPoint.CreateFromCoordinates(1429,x,y)end
local function select(owner)return owner:Select(1429,.41234567,.52345678)end

test('construction, empty checks and status never access native navigation',function()
    local owner,n=boot();assert(owner:Check())
    local s=owner:Status();assert(not s.borrowed and not s.restoreError and not s.change)
    assert(owner:Release() and not owner:Update(1) and #n.calls==0)
end)

test('an existing player pin is never acquired, replaced or cleared',function()
    for _,tracked in ipairs({false,true}) do
        local owner,n=boot();local p=point(.1,.2);n.point=p;n.user=tracked
        local ok,reason=select(owner)
        assert(not ok and reason=='waypoint_busy' and not owner:Status().borrowed)
        assert(owner:Release() and n.point==p and n.user==tracked and n.quest==99411 and n.writes==0)
    end
end)

test('our temporary pin restores the previous quest on release',function()
    for _,retain in ipairs({false,true}) do
        local owner,n=boot({retainQuest=retain});assert(select(owner) and owner:Check())
        assert(owner:Status().borrowed and n.point and n.user)
        assert(owner:Release() and not owner:Status().borrowed)
        assert(not n.point and not n.user and n.quest==99411)
    end
end)

test('a newer external pin is preserved without restoring the previous quest',function()
    local owner,n=boot();assert(select(owner));local p=point(.1,.2);n.point=p
    local writes=n.writes;local ok,detail=owner:Check()
    assert(not ok and detail:find('waypoint changed',1,true) and owner:Status().change==detail)
    assert(owner:Release() and n.point==p and n.writes==writes and n.quest==nil and n.restores==0)
end)

test('a newer external quest is preserved while our pin is cleared',function()
    local owner,n=boot();assert(select(owner));n.quest=77;n.user=false
    local ok,detail=owner:Check();assert(not ok and detail:find('quest 0 -> 77',1,true))
    assert(owner:Release() and not n.point and not n.user and n.quest==77 and n.restores==0)
end)

test('a foreign quest selected inside a setter is never adopted',function()
    local owner,n=boot();local setter=C_SuperTrack.SetSuperTrackedUserWaypoint
    C_SuperTrack.SetSuperTrackedUserWaypoint=function(on)setter(on);if on then n.quest=77 end end
    local ok,reason,detail=select(owner)
    assert(not ok and reason=='navigation_changed' and detail==owner:Status().change)
    assert(owner:Release() and not n.point and n.quest==77 and n.restores==0)
end)

test('selection checks ownership before writing another point',function()
    local owner,n=boot();assert(select(owner));local p=point(.1,.2);n.point=p
    local writes=n.writes;local ok,reason=owner:Select(1429,.6,.7)
    assert(not ok and reason=='navigation_changed' and n.point==p and n.writes==writes)
end)

test('a setter that writes then throws leaves only attributable state to release',function()
    for _,failure in ipairs({'writeFail','trackFail'}) do
        local owner,n=boot();n[failure]=true
        local ok,why=pcall(select,owner)
        assert(not ok and why:find(failure=='writeFail' and 'Setter failed after writing' or 'Tracking failed after switching',1,true))
        assert(owner:Status().borrowed and owner:Release())
        assert(not n.point and not n.user and n.quest==99411)
    end
end)

for _,outcome in ipairs({'reject','throw','written','external','new quest'}) do
test('a failed replacement cleans up only attributable points: '..outcome,function()
    local owner,n=boot()
    assert(select(owner))
    local previous,other=n.point,point(.1,.2)
    C_Map.SetUserWaypoint=function(p)
        if outcome=='written' then n.point=p
        elseif outcome=='external' then n.point=other
        elseif outcome=='new quest' then n.quest=77;n.user=false end
        if outcome=='reject' then return false end
        error('Replacement failed')
    end
    local ok,why=pcall(owner.Select,owner,1429,.6,.7)
    assert(not ok and why:find(outcome=='reject' and 'Waypoint rejected' or 'Replacement failed',1,true))
    if outcome=='reject' or outcome=='throw' then assert(n.point==previous) end
    local writes=n.writes
    assert(owner:Status().borrowed and owner:Release() and not owner:Status().borrowed)
    if outcome=='external' then
        assert(n.point==other and n.writes==writes and n.restores==0)
    elseif outcome=='new quest' then
        assert(not n.point and n.quest==77 and n.restores==0)
    else
        assert(not n.point and n.quest==99411 and not n.user and n.restores==1)
    end
end)
end

test('a failed clear retries restoration after the attributable point is gone',function()
    local owner,n=boot();assert(select(owner));n.clearFail=true
    assert(not owner:Release() and not n.point and owner:Status().borrowed)
    n.clearFail=false;assert(owner:Update(.25))
    assert(not n.user and n.quest==99411 and not owner:Status().borrowed)
end)

test('float coordinate rounding does not lose ownership',function()
    local owner,n=boot();local setter=C_Map.SetUserWaypoint
    C_Map.SetUserWaypoint=function(p)
        p.position.x=math.floor(p.position.x*1e7+.5)/1e7
        p.position.y=math.floor(p.position.y*1e7+.5)/1e7
        return setter(p)
    end
    assert(select(owner) and owner:Check() and owner:Release())
    assert(not n.point and not n.user and n.quest==99411)
end)

test('nil quest and tracking kind normalize to an empty state',function()
    local owner,n=boot();n.quest=nil
    C_SuperTrack.GetHighestPrioritySuperTrackingType=function()if n.user then return 1 end end
    assert(select(owner) and owner:Release())
    assert(not n.point and not n.user and n.quest==nil and n.restores==0)
end)

test('combat defers restoration and an immediate release can finish after combat',function()
    local owner,n=boot();assert(select(owner));n.combat=true;local writes=n.writes
    assert(not owner:Release() and owner:Status().restoreError:find('Restore deferred until out of combat',1,true))
    assert(not owner:Update(1) and n.writes==writes and owner:Status().borrowed)
    n.combat=false;assert(owner:Release(true))
    assert(not n.point and not n.user and n.quest==99411 and not owner:Status().restoreError)
end)

test('deferred restoration waits 250 ms and repeated release requests do not bypass it',function()
    local owner,n=boot();assert(select(owner));n.restoreFail=true
    assert(not owner:Release() and n.restores==1 and not n.point)
    assert(owner:Status().restoreError:find('Restore blocked',1,true))
    assert(not owner:Release() and not owner:Update(.125) and n.restores==1)
    assert(not owner:Release() and not owner:Update(.125) and n.restores==2)
    n.restoreFail=false
    assert(not owner:Release() and not owner:Update(.125) and n.restores==2)
    assert(owner:Update(.125) and n.restores==3 and n.quest==99411 and not n.user)
    assert(not owner:Status().borrowed and not owner:Status().restoreError)
end)

test('a newer external pin during deferred restoration is preserved',function()
    local owner,n=boot();assert(select(owner));n.restoreFail=true;assert(not owner:Release())
    local p=point(.1,.2);n.point=p;local writes=n.writes;n.restoreFail=false
    assert(owner:Update(.25) and not owner:Status().borrowed)
    assert(n.point==p and n.writes==writes and n.quest==nil and n.restores==1)
end)

test('a newer external quest during deferred restoration is preserved',function()
    local owner,n=boot();assert(select(owner));n.restoreFail=true;assert(not owner:Release())
    n.quest=77;n.user=false;n.restoreFail=false;local writes=n.writes
    assert(owner:Update(.25) and not owner:Status().borrowed)
    assert(not n.point and n.quest==77 and n.writes==writes and n.restores==1)
end)

test('updates never release an active sample lease or start a new one',function()
    local owner,n=boot();assert(select(owner));local writes=n.writes;local p=n.point
    assert(not owner:Update(1) and owner:Status().borrowed and n.point==p and n.writes==writes)
    assert(owner:Release());writes=n.writes
    assert(not owner:Update(1) and not owner:Status().borrowed and n.writes==writes)
end)

test('status is a local copy with no mutable ownership state',function()
    local owner,n=boot();assert(select(owner));local calls=#n.calls;local s=owner:Status()
    assert(s.borrowed and not s.backup and not s.ours and not s.point)
    s.borrowed=false;s.restoreError='foreign';s.change='foreign'
    assert(owner:Status().borrowed and not owner:Status().restoreError and not owner:Status().change)
    assert(#n.calls==calls and owner:Release() and n.quest==99411)
end)

test('higher priority tracking is neither acquired nor restored over',function()
    local owner,n=boot();n.kind=2
    local ok,reason=select(owner);assert(not ok and reason=='waypoint_busy' and n.writes==0)
    n.kind=nil;assert(select(owner));n.kind=2
    assert(not owner:Check() and owner:Release() and n.kind==2 and not n.point and n.user and n.restores==0)
end)

test('unsupported maps decline selection without navigation writes',function()
    local owner,n=boot();n.canSet=false
    local ok,reason=select(owner);assert(not ok and reason=='unavailable' and n.writes==0)
    assert(not owner:Status().borrowed)
end)

test('a successful setter that yields to a newer waypoint does not track it',function()
    local owner,n=boot();local external=point(.1,.2)
    C_Map.SetUserWaypoint=function() n.point=external;return true end
    local ok,reason=select(owner)
    assert(not ok and reason=='navigation_changed')
    assert(n.point==external and not n.user and n.quest==99411 and n.writes==0)
    assert(owner:Release() and n.point==external and n.quest==99411)
end)

test('a newer quest selected by a map setter is not cleared by tracking our pin',function()
    local owner,n=boot();local set=C_Map.SetUserWaypoint
    C_Map.SetUserWaypoint=function(p) set(p);n.quest=77;return true end
    local ok,reason=select(owner)
    assert(not ok and reason=='navigation_changed')
    assert(n.point and not n.user and n.quest==77)
    assert(owner:Release() and not n.point and n.quest==77 and n.restores==0)
end)

test('a replacement setter that reports success without writing never tracks stale navigation',function()
    local owner,n=boot();assert(select(owner))
    local before=n.writes
    C_Map.SetUserWaypoint=function()return true end
    local ok,reason=owner:Select(1429,.6,.7)
    assert(not ok and reason=='navigation_changed' and n.writes==before)
    assert(owner:Release() and not n.point and n.quest==99411)
end)

test('acquisition and selection retain native getter and setter order',function()
    local owner,n=boot();assert(select(owner))
    assert(table.concat(n.calls,',')==table.concat({
        'GetUserWaypoint','GetSuperTrackedQuestID','IsSuperTrackingUserWaypoint','GetHighestPrioritySuperTrackingType',
        'CanSetUserWaypointOnMap','CreateFromCoordinates','SetUserWaypoint',
        'GetUserWaypoint','GetSuperTrackedQuestID','IsSuperTrackingUserWaypoint','GetHighestPrioritySuperTrackingType',
        'SetSuperTrackedUserWaypoint',
        'GetUserWaypoint','GetSuperTrackedQuestID','IsSuperTrackingUserWaypoint','GetHighestPrioritySuperTrackingType'},','))
end)

io.write(('Waypoint owner: %d checks, %d failures\n'):format(count,failed))
if failed>0 then os.exit(1) end
