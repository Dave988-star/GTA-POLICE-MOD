local S = minetest.settings
local function num(k, d) local v=S:get(k); return v and tonumber(v) or d end

gta_police = {
    players = {}, zones = {}, witnesses = {}, integrations = {}, patrol_routes = {}, stations = {},
    config = {
        dispatch_interval=num("gta_police_dispatch_interval",8),
        decay_delay=num("gta_police_wanted_decay_delay",45),
        decay_interval=num("gta_police_wanted_decay_interval",30),
        police_speed=num("gta_police_police_speed",3.5),
        detection_radius=num("gta_police_detection_radius",28),
        max_units=num("gta_police_max_units_per_player",6),
        arrest_distance=num("gta_police_arrest_distance",2.5),
        witness_radius=num("gta_police_witness_radius",22),
        witness_chance=num("gta_police_witness_chance",80),
        search_duration=num("gta_police_search_duration",50),
        scan_interval=num("gta_police_witness_scan_interval",2),
        patrol_speed=num("gta_police_patrol_speed",2.2),
        rapid_speed=num("gta_police_rapid_speed",4.4),
        heavy_speed=num("gta_police_heavy_speed",3.0),
        cruiser_speed=num("gta_police_cruiser_speed",5.2),
        vehicle_call_level=num("gta_police_vehicle_call_level",3),
        vehicle_call_cooldown=num("gta_police_vehicle_call_cooldown",35),
        npc_prefixes={"mobs_npc:", "mobs_npc.", "mobs_npc_"},
    }
}
local enabled=S:get_bool("gta_police_enabled",true)
local STAR="★"
local storage=minetest.get_mod_storage()
local saved_stations=storage:get_string("stations")
if saved_stations~="" then
    local ok,data=pcall(minetest.deserialize,saved_stations)
    if ok and type(data)=="table" then gta_police.stations=data end
end
local saved_routes=storage:get_string("patrol_routes")
if saved_routes~="" then
    local ok,data=pcall(minetest.deserialize,saved_routes)
    if ok and type(data)=="table" then gta_police.patrol_routes=data end
end
local function save_routes()
    storage:set_string("patrol_routes",minetest.serialize(gta_police.patrol_routes))
end
local function save_stations()
    storage:set_string("stations",minetest.serialize(gta_police.stations))
end
local jail_pos=nil
local saved_jail=storage:get_string("jail_pos")
if saved_jail~="" then
    local ok,data=pcall(minetest.deserialize,saved_jail)
    if ok and type(data)=="table" and data.x and data.y and data.z then jail_pos=data end
end
local JAIL_SECONDS=45

local function pname(p)
    if type(p)=="string" then return p end
    if p and p.is_player and p:is_player() then return p:get_player_name() end
end
local function state(name)
    if not gta_police.players[name] then
        gta_police.players[name]={wanted=0,last_crime=0,decay=0,dispatch=0,hud=nil,last_pos=nil,last_seen=0,jail_until=0}
    end
    return gta_police.players[name]
end
local function dist(a,b)
    local x,y,z=a.x-b.x,a.y-b.y,a.z-b.z
    return math.sqrt(x*x+y*y+z*z)
end
local function los(a,b)
    if not minetest.raycast then return true end
    local ray=minetest.raycast(a,b,false,true)
    for hit in ray do
        if hit.type=="node" then
            local n=minetest.get_node_or_nil(hit.under)
            local d=n and minetest.registered_nodes[n.name]
            if d and d.walkable then return false end
        end
    end
    return true
end

function gta_police.get_wanted(p) local n=pname(p); return n and state(n).wanted or 0 end
function gta_police.update_hud(name)
    local p=minetest.get_player_by_name(name); if not p then return end
    local st=state(name)
    if st.hud then p:hud_remove(st.hud); st.hud=nil end
    if st.wanted>0 then
        st.hud=p:hud_add({hud_elem_type="text",position={x=1,y=0},offset={x=-24,y=48},
            text=string.rep(STAR.." ",st.wanted),number=0xFFD43B,scale={x=100,y=20},alignment={x=1,y=0}})
    end
end
function gta_police.set_wanted(p,level)
    local n=pname(p); if not n then return 0 end
    local st=state(n); st.wanted=math.max(0,math.min(6,math.floor(tonumber(level) or 0)))
    st.last_crime=minetest.get_gametime(); st.decay=0; gta_police.update_hud(n); return st.wanted
end
function gta_police.add_wanted(p,amount,reason)
    local n=pname(p); if not n then return 0 end
    local st=state(n); local old=st.wanted
    st.wanted=math.max(0,math.min(6,old+math.max(1,math.floor(tonumber(amount) or 1))))
    st.last_crime=minetest.get_gametime(); st.decay=0; st.reason=reason
    local player=minetest.get_player_by_name(n)
    if player then st.last_pos=player:get_pos() end
    st.last_seen=minetest.get_gametime()
    gta_police.update_hud(n)
    if st.wanted>old then minetest.chat_send_player(n,"[Police] Wanted level: "..st.wanted.."/6") end
    return st.wanted
end
function gta_police.clear_wanted(p) return gta_police.set_wanted(p,0) end

function gta_police.register_crime(player,crime,severity,opts)
    if not enabled or not player or not player:is_player() then return false end
    local values={assault=1,property=1,weapon=1,trespass=1,major=2}
    gta_police.add_wanted(player,tonumber(severity) or values[crime] or 1,crime)
    opts=opts or {}
    if opts.witnessed~=false then gta_police.notify_witnesses(player,crime) end
    return true
end

-- Integrations can call this when a civilian NPC is attacked by another NPC.
-- The aggressor must be a player object or a Lua entity object.
function gta_police.report_npc_combat(civilian,aggressor,crime)
    if not enabled or not civilian or not civilian.get_pos or not aggressor then return false end
    local pos=civilian:get_pos()
    if not pos then return false end
    if aggressor.is_player and aggressor:is_player() then
        return gta_police.register_crime(aggressor,crime or "assault",1)
    end
    local ent=aggressor.get_luaentity and aggressor:get_luaentity()
    if ent and ent.owner and minetest.get_player_by_name(ent.owner) then
        return gta_police.register_crime(minetest.get_player_by_name(ent.owner),crime or "assault",1)
    end
    -- Unowned NPC-on-NPC conflict is recorded as a local incident for police dispatch.
    gta_police.incidents=gta_police.incidents or {}
    table.insert(gta_police.incidents,{pos={x=pos.x,y=pos.y,z=pos.z},time=minetest.get_gametime(),kind=crime or "npc_combat"})
    return true
end

-- Optional vehicle mods register a callback receiving (player, wanted_level).
-- The adapter is responsible for creating/driving its own compatible vehicle.
function gta_police.register_vehicle_adapter(modname,callback)
    if type(modname)~="string" or type(callback)~="function" then return false end
    gta_police.vehicle_adapters=gta_police.vehicle_adapters or {}
    gta_police.vehicle_adapters[modname]=callback
    return true
end

function gta_police.register_zone(name,minp,maxp,wanted)
    gta_police.zones[name]={min=minp,max=maxp,wanted=wanted or 1}
end
function gta_police.unregister_zone(name) gta_police.zones[name]=nil end

-- NPC integrations: framework mods can explicitly register civilians. Automatic
-- prefix scanning is conservative and only treats entities with configured names as witnesses.
function gta_police.register_witness(obj,framework)
    if not obj or not obj.get_pos then return false end
    gta_police.witnesses[obj]={framework=framework or "external",registered=minetest.get_gametime()}
    return true
end
function gta_police.unregister_witness(obj) gta_police.witnesses[obj]=nil end
function gta_police.register_civilian_entity(entity_name,framework)
    if type(entity_name)~="string" or not minetest.registered_entities[entity_name] then return false end
    gta_police.civilian_entities=gta_police.civilian_entities or {}
    gta_police.civilian_entities[entity_name]=framework or "custom"
    return true
end

local function entity_is_witness(obj,ent)
    if not ent or not ent.name then return false end
    local known=gta_police.civilian_entities and gta_police.civilian_entities[ent.name]
    if known then return known end
    for _,prefix in ipairs(gta_police.config.npc_prefixes) do
        if ent.name:sub(1,#prefix)==prefix then return "mobs_npc" end
    end
    -- Mobs Redo NPCs can opt in by setting gta_police_civilian=true in their entity definition.
    local def=minetest.registered_entities[ent.name]
    if def and def.gta_police_civilian==true then return "mobs_redo" end
    return false
end

function gta_police.report_crime(witness_pos,player,crime)
    if not player or not player:is_player() then return false end
    local n=player:get_player_name(); local st=state(n)
    st.last_pos=player:get_pos(); st.last_seen=minetest.get_gametime()
    st.reported=true
    minetest.chat_send_player(n,"[Police] A civilian witnessed your "..tostring(crime or "crime").."!")
    return true
end

function gta_police.notify_witnesses(player,crime)
    local ppos=player:get_pos()
    local found=false
    -- Prune dead references and scan nearby active objects for registered/recognised NPCs.
    for obj,meta in pairs(gta_police.witnesses) do
        if not obj or not obj:get_pos() then gta_police.witnesses[obj]=nil end
    end
    for _,obj in ipairs(minetest.get_objects_inside_radius(ppos,gta_police.config.witness_radius)) do
        if not obj:is_player() then
            local ent=obj:get_luaentity()
            local framework=entity_is_witness(obj,ent)
            if framework then
                gta_police.register_witness(obj,framework)
                local wpos=obj:get_pos()
                if wpos and los({x=ppos.x,y=ppos.y+1,z=ppos.z},{x=wpos.x,y=wpos.y+1,z=wpos.z})
                    and math.random(100)<=gta_police.config.witness_chance then
                    gta_police.report_crime(wpos,player,crime)
                    found=true
                    break
                end
            end
        end
    end
    return found
end

local function inside(pos,z)
    return pos.x>=math.min(z.min.x,z.max.x) and pos.x<=math.max(z.min.x,z.max.x)
    and pos.y>=math.min(z.min.y,z.max.y) and pos.y<=math.max(z.min.y,z.max.y)
    and pos.z>=math.min(z.min.z,z.max.z) and pos.z<=math.max(z.min.z,z.max.z)
end
local function count_police(name,center)
    local c=0
    for _,o in ipairs(minetest.get_objects_inside_radius(center,100)) do
        local e=o:get_luaentity()
        if e and e.name=="gta_police:officer" and e.target_name==name then c=c+1 end
    end
    return c
end
local function spawn_officer(player,response_type)
    local p=player:get_pos()
    local nearest,nearest_d=nil,math.huge
    for _,station in pairs(gta_police.stations) do
        local sd=dist(p,station)
        if sd<nearest_d and sd<=160 then nearest,nearest_d=station,sd end
    end
    local origin=nearest or p
    local a=math.random()*math.pi*2; local d=math.random(4,8)
    local pos={x=origin.x+math.cos(a)*d,y=origin.y+1,z=origin.z+math.sin(a)*d}
    local obj=minetest.add_entity(pos,"gta_police:officer")
    if obj then
        local e=obj:get_luaentity()
        if e then
            e.target_name=player:get_player_name()
            e.response_type=response_type or "patrol"
            if e.response_type=="rapid" then obj:set_properties({hp_max=40,nametag="Police Rapid Response"})
            elseif e.response_type=="heavy" then obj:set_properties({hp_max=65,nametag="Police Tactical Unit"}) end
        end
    end
end


local function get_path(pos,goal)
    if not minetest.find_path then return nil end
    local ok,path=pcall(minetest.find_path,pos,goal,32,2,4,"A*")
    if ok and type(path)=="table" and #path>0 then return path end
    return nil
end
local function move_toward(self,pos,goal,speed)
    local dx,dz=goal.x-pos.x,goal.z-pos.z
    local flat=math.sqrt(dx*dx+dz*dz)
    if flat<0.35 then
        local v=self.object:get_velocity()
        self.object:set_velocity({x=0,y=v.y,z=0})
        return true
    end
    self.object:set_yaw(math.atan2(dz,dx)-math.pi/2)
    local v=self.object:get_velocity()
    local dy=goal.y-pos.y
    local jump=v.y
    if dy>0.6 and math.abs(dx)+math.abs(dz)<2.2 then jump=5 end
    self.object:set_velocity({x=dx/flat*speed,y=jump,z=dz/flat*speed})
    return false
end

minetest.register_entity("gta_police:officer",{
    initial_properties={physical=true,collide_with_objects=true,collisionbox={-0.3,-1,-0.3,0.3,0.8,0.3},
        visual="mesh",mesh="character.b3d",textures={"character.png"},visual_size={x=1,y=1},
        hp_max=30,nametag="Police Officer",nametag_color="#5B9BD5"},
    target_name=nil, incident_pos=nil, incident_until=0, patrol_route=nil, patrol_index=1, timer=0, path_timer=0, path=nil, path_index=1, response_type="patrol",
    on_activate=function(self)
        self.object:set_acceleration({x=0,y=-9.8,z=0})
        self.object:set_properties({static_save=false})
        if self.response_type=="rapid" then
            self.object:set_properties({hp_max=40,nametag="Police Rapid Response"})
        elseif self.response_type=="heavy" then
            self.object:set_properties({hp_max=65,nametag="Police Tactical Unit"})
        end
    end,
    on_step=function(self,dt)
        self.timer=self.timer+dt
        self.path_timer=self.path_timer+dt
        if self.timer<0.15 then return end
        self.timer=0
        local pos=self.object:get_pos()
        if not pos then return end
        local goal, speed, target_player
        if self.incident_pos and minetest.get_gametime()<=self.incident_until then
            goal=self.incident_pos
            speed=gta_police.config.rapid_speed
        elseif self.target_name then
            target_player=minetest.get_player_by_name(self.target_name)
            if not target_player or gta_police.get_wanted(target_player)<=0 then self.object:remove(); return end
            local tp=target_player:get_pos()
            local st=state(self.target_name)
            local d=dist(pos,tp)
            local visible=d<=gta_police.config.detection_radius and los({x=pos.x,y=pos.y+1,z=pos.z},{x=tp.x,y=tp.y+1,z=tp.z})
            if visible then st.last_pos=tp; st.last_seen=minetest.get_gametime() end
            goal=visible and tp or ((st.last_pos and minetest.get_gametime()-st.last_seen<=gta_police.config.search_duration) and st.last_pos)
            if not goal then
                local v=self.object:get_velocity()
                self.object:set_velocity({x=0,y=v.y,z=0}); self.path=nil; return
            end
            if d<=gta_police.config.arrest_distance and visible and math.abs(tp.y-pos.y)<3 then
                gta_police.clear_wanted(target_player)
                local arrested_state=state(self.target_name)
                if jail_pos then
                    target_player:set_pos({x=jail_pos.x,y=jail_pos.y+1,z=jail_pos.z})
                    arrested_state.jail_until=minetest.get_gametime()+JAIL_SECONDS
                    minetest.chat_send_player(self.target_name,"[Police] Arrested and taken to the police station. Release in 45 seconds.")
                else
                    minetest.chat_send_player(self.target_name,"[Police] Arrested. Wanted level cleared. (No jail location configured.)")
                end
                self.object:remove(); return
            end
            local level=gta_police.get_wanted(target_player)
            if self.response_type=="rapid" then speed=gta_police.config.rapid_speed
            elseif self.response_type=="heavy" then speed=gta_police.config.heavy_speed
            else speed=gta_police.config.police_speed+(level-1)*0.2 end
        else
            local route=gta_police.patrol_routes[self.patrol_route or ""]
            if not route or #route<2 then self.object:remove(); return end
            self.patrol_index=((self.patrol_index-1)%#route)+1
            goal=route[self.patrol_index]
            speed=gta_police.config.patrol_speed
            if dist(pos,goal)<1.5 then
                self.patrol_index=self.patrol_index%#route+1
                goal=route[self.patrol_index]
                self.path=nil
            end
        end
        if not goal then return end
        if self.path_timer>=1 or not self.path then
            self.path_timer=0
            self.path=get_path(pos,goal)
            self.path_index=1
        end
        local waypoint=goal
        if self.path and #self.path>0 then
            while self.path_index<#self.path do
                local wp=self.path[self.path_index]
                if dist(pos,{x=wp.x+0.5,y=wp.y,z=wp.z+0.5})>1.0 then break end
                self.path_index=self.path_index+1
            end
            local wp=self.path[self.path_index]
            if wp then waypoint={x=wp.x+0.5,y=wp.y,z=wp.z+0.5} end
        end
        -- If no path is available, stop rather than pushing blindly into a wall.
        if not self.path or #self.path==0 then
            local v=self.object:get_velocity()
            self.object:set_velocity({x=0,y=v.y,z=0})
            return
        end
        move_toward(self,pos,waypoint,speed)
    end,
})


-- NPC-on-NPC incidents create a short investigation response at the scene.
function gta_police.dispatch_incident(pos)
    if not pos then return false end
    local obj=minetest.add_entity({x=pos.x+2,y=pos.y+1,z=pos.z+2},"gta_police:officer")
    if not obj then return false end
    local ent=obj:get_luaentity()
    if ent then
        ent.incident_pos={x=pos.x,y=pos.y,z=pos.z}
        ent.incident_until=minetest.get_gametime()+35
        ent.response_type="rapid"
        obj:set_properties({hp_max=40,nametag="Police Incident Response"})
    end
    return true
end

-- Public incident API for NPC mods, missions and city systems.
-- kind is descriptive metadata; the police AI investigates the supplied location.
function gta_police.report_incident(pos,kind)
    if not enabled or type(pos)~="table" or not pos.x or not pos.y or not pos.z then return false end
    gta_police.incidents=gta_police.incidents or {}
    table.insert(gta_police.incidents,{pos={x=pos.x,y=pos.y,z=pos.z},time=minetest.get_gametime(),kind=tostring(kind or "emergency"),reported=true})
    return true
end

function gta_police.add_station(name,pos)
    if type(name)~="string" or name=="" or type(pos)~="table" then return false end
    gta_police.stations[name]={x=pos.x,y=pos.y,z=pos.z}
    save_stations()
    return true
end
function gta_police.remove_station(name)
    if not gta_police.stations[name] then return false end
    gta_police.stations[name]=nil; save_stations(); return true
end

function gta_police.add_patrol_point(route,pos)
    if type(route)~="string" or route=="" or not pos then return false end
    gta_police.patrol_routes[route]=gta_police.patrol_routes[route] or {}
    table.insert(gta_police.patrol_routes[route],{x=pos.x,y=pos.y,z=pos.z})
    save_routes()
    return #gta_police.patrol_routes[route]
end
function gta_police.clear_patrol(route) gta_police.patrol_routes[route]=nil; save_routes() end
function gta_police.spawn_patrol(route,count)
    local points=gta_police.patrol_routes[route]
    if not points or #points<2 then return 0 end
    local spawned=0
    for i=1,math.max(1,math.min(tonumber(count) or 1,10)) do
        local point=points[((i-1)%#points)+1]
        local obj=minetest.add_entity({x=point.x,y=point.y+1,z=point.z},"gta_police:officer")
        if obj then
            local ent=obj:get_luaentity()
            if ent then ent.patrol_route=route; ent.patrol_index=((i-1)%#points)+1 end
            spawned=spawned+1
        end
    end
    return spawned
end


local function dispatch(p)
    local n=p:get_player_name(); local wanted=gta_police.get_wanted(n)
    local desired=math.min(gta_police.config.max_units,wanted)
    local current=count_police(n,p:get_pos())
    local response=wanted>=5 and "heavy" or (wanted>=3 and "rapid" or "patrol")
    for _=current+1,desired do spawn_officer(p,response) end
    -- Ask installed vehicle adapters for a cruiser once per cooldown, from level 3.
    if wanted>=gta_police.config.vehicle_call_level then
        local st=state(n); local now=minetest.get_gametime()
        if not st.last_vehicle_call or now-st.last_vehicle_call>=gta_police.config.vehicle_call_cooldown then
            st.last_vehicle_call=now
            for modname,callback in pairs(gta_police.vehicle_adapters or {}) do
                local ok,err=pcall(callback,p,wanted)
                if not ok then minetest.log("error","[gta_police] Vehicle adapter "..modname.." failed: "..tostring(err)) end
            end
            -- Native Luanti cruiser is part of this mod; external adapters remain optional.
            if gta_police.spawn_cruiser then gta_police.spawn_cruiser(p,wanted) end
        end
    end
end

local timer=0
minetest.register_globalstep(function(dt)
    if not enabled then return end
    timer=timer+dt
    if timer>=gta_police.config.scan_interval then
        timer=0
        for _,p in ipairs(minetest.get_connected_players()) do
            local pos=p:get_pos()
            for _,o in ipairs(minetest.get_objects_inside_radius(pos,gta_police.config.witness_radius)) do
                if not o:is_player() then
                    local ent=o:get_luaentity()
                    local f=entity_is_witness(o,ent)
                    if f then gta_police.register_witness(o,f) end
                end
            end
        end
    end
    if gta_police.incidents and #gta_police.incidents>0 then
        local incident=table.remove(gta_police.incidents,1)
        gta_police.dispatch_incident(incident.pos)
    end
    for _,p in ipairs(minetest.get_connected_players()) do
        local n=p:get_player_name(); local st=state(n); local now=minetest.get_gametime()
        if st.jail_until and st.jail_until>0 then
            if now>=st.jail_until then
                st.jail_until=0
                minetest.chat_send_player(n,"[Police] Your detention period is over.")
            elseif jail_pos and dist(p:get_pos(),jail_pos)>8 then
                p:set_pos({x=jail_pos.x,y=jail_pos.y+1,z=jail_pos.z})
            end
        end
        st.dispatch=st.dispatch+dt; st.decay=st.decay+dt
        for _,z in pairs(gta_police.zones) do
            if inside(p:get_pos(),z) and st.wanted<z.wanted then gta_police.add_wanted(p,z.wanted-st.wanted,"restricted area") end
        end
        if st.wanted>0 and now-st.last_crime>=gta_police.config.decay_delay and st.decay>=gta_police.config.decay_interval then
            st.decay=0; st.wanted=math.max(0,st.wanted-1); gta_police.update_hud(n)
        end
        if st.dispatch>=gta_police.config.dispatch_interval then st.dispatch=0; dispatch(p) end
    end
end)

minetest.register_on_joinplayer(function(p) state(p:get_player_name()); gta_police.update_hud(p:get_player_name()) end)
minetest.register_on_leaveplayer(function(p) local s=gta_police.players[p:get_player_name()]; if s then s.hud=nil end end)
minetest.register_on_punchplayer(function(victim,hitter)
    if hitter and hitter:is_player() and victim:get_player_name()~=hitter:get_player_name() then
        gta_police.register_crime(hitter,"assault",1)
    end
end)

local function cmd(name,param)
    local target=param~="" and param or name
    if target~=name and not minetest.check_player_privs(name,{server=true}) then return nil,"Server privilege required." end
    return target
end
minetest.register_chatcommand("wanted",{params="[player]",description="Show wanted level",func=function(n,p)
    local t,e=cmd(n,p); if not t then return false,e end
    return true,t.." wanted level: "..gta_police.get_wanted(t).."/6"
end})
minetest.register_chatcommand("gp_set",{params="<0-6>",description="Set wanted level",func=function(n,p)
    local l=tonumber(p); if not l or l<0 or l>6 then return false,"Use 0 through 6." end
    gta_police.set_wanted(n,l); return true,"Wanted level set to "..l
end})
minetest.register_chatcommand("gp_crime",{params="<assault|property|weapon|trespass|major>",description="Test crime event",func=function(n,p)
    local valid={assault=true,property=true,weapon=true,trespass=true,major=true}
    if not valid[p] then return false,"Invalid crime type." end
    gta_police.register_crime(minetest.get_player_by_name(n),p); return true,"Crime registered."
end})
minetest.register_chatcommand("gp_clear",{params="[player]",description="Clear wanted level",func=function(n,p)
    local t,e=cmd(n,p); if not t then return false,e end
    gta_police.clear_wanted(t); return true,"Wanted level cleared."
end})
minetest.register_chatcommand("gp_response",{params="<player> <patrol|rapid|heavy>",description="Request a police response type (server only)",func=function(name,param)
    if not minetest.check_player_privs(name,{server=true}) then return false,"Server privilege required." end
    local target,kind=param:match("^(%S+)%s+(%S+)$")
    if not target or not minetest.get_player_by_name(target) then return false,"Player not found." end
    if kind~="patrol" and kind~="rapid" and kind~="heavy" then return false,"Use patrol, rapid or heavy." end
    spawn_officer(minetest.get_player_by_name(target),kind)
    return true,"Spawned "..kind.." response for "..target.."."
end})

minetest.register_chatcommand("gp_witnesses",{description="Count currently tracked civilian witnesses",func=function()
    local c=0; for o,_ in pairs(gta_police.witnesses) do if o and o:get_pos() then c=c+1 end end
    return true,"Tracked civilian witnesses: "..c
end})


local function server_only(name)
    return minetest.check_player_privs(name,{server=true})
end
minetest.register_chatcommand("gp_patrol_add",{params="<route>",description="Add your current position to a police patrol route",func=function(name,param)
    if not server_only(name) then return false,"Server privilege required." end
    if param=="" then return false,"Usage: /gp_patrol_add <route>" end
    local p=minetest.get_player_by_name(name)
    local pos=p and p:get_pos()
    if not pos then return false,"Player position unavailable." end
    local count=gta_police.add_patrol_point(param,pos)
    return true,"Added patrol point "..count.." to route '"..param.."'. Add at least two points."
end})
minetest.register_chatcommand("gp_patrol_spawn",{params="<route> [count]",description="Spawn officers to patrol a route",func=function(name,param)
    if not server_only(name) then return false,"Server privilege required." end
    local route,count=param:match("^(%S+)%s*(%d*)$")
    if not route then return false,"Usage: /gp_patrol_spawn <route> [count]" end
    local n=gta_police.spawn_patrol(route,tonumber(count) or 1)
    return n>0,n>0 and ("Spawned "..n.." patrol officer(s).") or "Route needs at least two patrol points."
end})
minetest.register_chatcommand("gp_patrol_clear",{params="<route>",description="Delete a patrol route",func=function(name,param)
    if not server_only(name) then return false,"Server privilege required." end
    if param=="" or not gta_police.patrol_routes[param] then return false,"Route not found." end
    gta_police.clear_patrol(param); return true,"Patrol route cleared."
end})
minetest.register_chatcommand("gp_patrol_list",{description="List patrol routes",func=function(name)
    local out={}
    for route,points in pairs(gta_police.patrol_routes) do table.insert(out,route.." ("..#points.." points)") end
    table.sort(out)
    return true,#out>0 and table.concat(out,", ") or "No patrol routes configured."
end})

-- Police station and detention administration. All commands are server-only.
minetest.register_chatcommand("gp_station_add",{params="<name>",description="Register a police station at your position",func=function(name,param)
    if not server_only(name) then return false,"Server privilege required." end
    if param=="" then return false,"Usage: /gp_station_add <name>" end
    local p=minetest.get_player_by_name(name); if not p then return false,"Player unavailable." end
    gta_police.add_station(param,p:get_pos())
    return true,"Police station '"..param.."' saved at your position."
end})
minetest.register_chatcommand("gp_station_remove",{params="<name>",description="Remove a registered police station",func=function(name,param)
    if not server_only(name) then return false,"Server privilege required." end
    local removed=gta_police.remove_station(param)
    return removed,removed and "Station removed." or "Station not found."
end})
minetest.register_chatcommand("gp_station_list",{description="List registered police stations",func=function()
    local names={}; for n,_ in pairs(gta_police.stations) do names[#names+1]=n end; table.sort(names)
    return true,#names>0 and table.concat(names,", ") or "No police stations registered."
end})
minetest.register_chatcommand("gp_jail_set",{description="Set the detention location at your current position",func=function(name)
    if not server_only(name) then return false,"Server privilege required." end
    local p=minetest.get_player_by_name(name); if not p then return false,"Player unavailable." end
    jail_pos=p:get_pos(); storage:set_string("jail_pos",minetest.serialize(jail_pos))
    return true,"Jail location saved."
end})
minetest.register_chatcommand("gp_jail_release",{params="[player]",description="Release a detained player",func=function(name,param)
    if not server_only(name) then return false,"Server privilege required." end
    local target=param~="" and param or name; local p=minetest.get_player_by_name(target)
    if not p then return false,"Player not online." end
    state(target).jail_until=0
    minetest.chat_send_player(target,"[Police] You have been released.")
    return true,"Released "..target.."."
end})
minetest.register_chatcommand("gp_call",{params="<incident>",description="Report an emergency at your current location",func=function(name,param)
    if param=="" then return false,"Usage: /gp_call <incident>" end
    local p=minetest.get_player_by_name(name); if not p then return false,"Player unavailable." end
    gta_police.report_incident(p:get_pos(),param)
    return true,"Emergency call sent."
end})

-- Wrap recognised civilian NPC punch callbacks after all mods have registered.
-- Existing callbacks are preserved and invoked unchanged.
minetest.register_on_mods_loaded(function()
    for entity_name,def in pairs(minetest.registered_entities) do
        local is_civilian=entity_is_witness(nil,{name=entity_name})
        if is_civilian and not def.gta_police_combat_hooked then
            local old=def.on_punch
            def.on_punch=function(self,puncher,time_from_last_punch,tool_capabilities,dir,damage)
                if puncher and puncher.is_player and puncher:is_player() then
                    gta_police.report_npc_combat(self.object,puncher,"assault")
                end
                if old then return old(self,puncher,time_from_last_punch,tool_capabilities,dir,damage) end
            end
            def.gta_police_combat_hooked=true
        end
    end
end)

-- Report which optional frameworks are present. Mobs Redo entities can opt in
-- with gta_police_civilian=true in their entity definition; mobs_npc prefix is
-- recognised automatically. Other mods can call register_civilian_entity().
for _,m in ipairs({"mobs","mobs_npc","automobiles","streets"}) do
    if minetest.get_modpath(m) then gta_police.integrations[m]=true; minetest.log("action","[gta_police] Detected optional mod: "..m) end
end
minetest.log("action","[gta_police] v0.7 loaded.")


minetest.register_chatcommand("gp_cruiser_spawn",{
    params="[player]",
    description="Spawn a police cruiser for yourself or a player (server privilege)",
    func=function(name,param)
        if not minetest.check_player_privs(name,{server=true}) then
            return false,"Server privilege required."
        end
        local target=param~="" and param or name
        local player=minetest.get_player_by_name(target)
        if not player then return false,"Player not online." end
        if gta_police.spawn_cruiser(player,math.max(1,gta_police.get_wanted(player))) then
            return true,"Police cruiser dispatched for "..target.."."
        end
        return false,"A cruiser is already active nearby or could not spawn."
    end
})

minetest.register_chatcommand("gp_vehicle_adapters",{
    description="List registered optional vehicle-mod adapters",
    func=function()
        local names={}
        for name,_ in pairs(gta_police.vehicle_adapters or {}) do names[#names+1]=name end
        table.sort(names)
        return true,#names>0 and table.concat(names,", ") or
            "No external vehicle adapters registered. Native police cruisers are available."
    end
})

dofile(minetest.get_modpath("gta_police").."/vehicle.lua")
minetest.log("action","[gta_police] v0.8 Ultimate loaded.")


minetest.register_chatcommand("gp_cruiser_patrol",{
    params="<route> [count]",
    description="Spawn police cruisers to patrol a saved route (server privilege)",
    func=function(name,param)
        if not minetest.check_player_privs(name,{server=true}) then
            return false,"Server privilege required."
        end
        local route,count=param:match("^(%S+)%s*(%d*)$")
        if not route then return false,"Usage: /gp_cruiser_patrol <route> [count]" end
        local n=gta_police.spawn_cruiser_patrol(route,tonumber(count) or 1)
        return n>0,n>0 and ("Spawned "..n.." patrol cruiser(s).") or
            "Route needs at least two saved patrol points."
    end
})
