
-- Native police cruiser. This is a Luanti mod entity, not an external application.
local function cruiser_distance(a,b)
    local x,y,z=a.x-b.x,a.y-b.y,a.z-b.z
    return math.sqrt(x*x+y*y+z*z)
end

local function cruiser_path(pos,target)
    if not minetest.find_path then return nil end
    local ok,path=pcall(minetest.find_path,pos,target,40,1,4,"A*")
    if ok and type(path)=="table" and #path>0 then return path end
    return nil
end

local function cruiser_lights(pos)
    if not minetest.add_particlespawner then return end
    minetest.add_particlespawner({
        amount=2, time=0.12,
        minpos={x=pos.x-0.35,y=pos.y+1.0,z=pos.z},
        maxpos={x=pos.x+0.35,y=pos.y+1.1,z=pos.z},
        minvel={x=0,y=0,z=0}, maxvel={x=0,y=0,z=0},
        minacc={x=0,y=0,z=0}, maxacc={x=0,y=0,z=0},
        minexptime=0.18, maxexptime=0.25,
        minsize=5, maxsize=7, texture="gta_police_light.png",
        glow=14, vertical=false
    })
end

minetest.register_entity("gta_police:cruiser",{
    initial_properties={
        physical=true, collide_with_objects=false,
        collisionbox={-0.9,-0.35,-1.8,0.9,0.85,1.8},
        visual="mesh", mesh="gta_police_cruiser.obj",
        textures={"gta_police_cruiser.png"},
        visual_size={x=1,y=1}, makes_footstep_sound=false,
        hp_max=100, static_save=false,
    },
    on_activate=function(self,staticdata)
        self.timer=0; self.path_timer=0; self.light_timer=0
        self.path=nil; self.path_index=1
        self.target_name=nil; self.siren_handle=nil
        self.object:set_armor_groups({immortal=1})
    end,
    on_deactivate=function(self)
        if self.siren_handle then minetest.sound_stop(self.siren_handle) end
    end,
    on_step=function(self,dt)
        self.timer=self.timer+dt
        self.path_timer=self.path_timer+dt
        self.light_timer=self.light_timer+dt
        if self.timer<0.12 then return end
        self.timer=0
        local pos=self.object:get_pos()
        if not pos then return end
        if self.light_timer>=0.22 then
            self.light_timer=0
            cruiser_lights(pos)
        end

        local player=self.target_name and minetest.get_player_by_name(self.target_name)
        local goal, pursuit_speed
        if self.target_name then
            if not player or gta_police.get_wanted(player)<=0 then
                if self.siren_handle then minetest.sound_stop(self.siren_handle); self.siren_handle=nil end
                self.object:remove()
                return
            end
            if not self.siren_handle then
                self.siren_handle=minetest.sound_play("gta_police_siren",{
                    object=self.object,gain=0.55,max_hear_distance=55,loop=true
                })
            end
            goal=player:get_pos()
            pursuit_speed=math.min(gta_police.config.cruiser_speed or 5.2,
                2.8+gta_police.get_wanted(player)*0.35)
        else
            if self.siren_handle then minetest.sound_stop(self.siren_handle); self.siren_handle=nil end
            local route=gta_police.patrol_routes[self.patrol_route or ""]
            if not route or #route<2 then self.object:remove(); return end
            self.patrol_index=((self.patrol_index or 1)-1)%#route+1
            goal=route[self.patrol_index]
            if cruiser_distance(pos,goal)<3 then
                self.patrol_index=self.patrol_index%#route+1
                goal=route[self.patrol_index]
                self.path=nil
            end
            pursuit_speed=math.min(3.2,gta_police.config.cruiser_speed or 5.2)
        end

        if self.path_timer>=0.8 or not self.path then
            self.path_timer=0
            self.path=cruiser_path(pos,goal)
            self.path_index=1
        end
        if not self.path or #self.path==0 then
            local vel=self.object:get_velocity()
            self.object:set_velocity({x=0,y=vel.y,z=0})
            return
        end
        while self.path_index<#self.path do
            local wp=self.path[self.path_index]
            if cruiser_distance(pos,{x=wp.x+0.5,y=wp.y,z=wp.z+0.5})>1.7 then break end
            self.path_index=self.path_index+1
        end
        local wp=self.path[self.path_index]
        if not wp then return end
        local dest={x=wp.x+0.5,y=wp.y,z=wp.z+0.5}
        local dx,dz=dest.x-pos.x,dest.z-pos.z
        local flat=math.sqrt(dx*dx+dz*dz)
        if flat>0.15 then
            self.object:set_velocity({x=dx/flat*pursuit_speed,y=self.object:get_velocity().y,z=dz/flat*pursuit_speed})
            self.object:set_yaw(math.atan2(dx,dz))
        else
            local vel=self.object:get_velocity()
            self.object:set_velocity({x=0,y=vel.y,z=0})
        end
    end,
})

function gta_police.spawn_cruiser(player,wanted)
    if not player or not player:is_player() then return false end
    local name=player:get_player_name()
    local center=player:get_pos()
    for _,obj in ipairs(minetest.get_objects_inside_radius(center,180)) do
        local ent=obj:get_luaentity()
        if ent and ent.name=="gta_police:cruiser" and ent.target_name==name then
            return false
        end
    end
    local origin=center
    local nearest,nearest_d=nil,math.huge
    for _,station in pairs(gta_police.stations or {}) do
        local d=cruiser_distance(center,station)
        if d<nearest_d and d<=140 then nearest,nearest_d=station,d end
    end
    if nearest then origin=nearest end
    local angle=math.random()*math.pi*2
    local offset=nearest and 5 or 9
    local spawn={x=origin.x+math.cos(angle)*offset,y=origin.y+1,z=origin.z+math.sin(angle)*offset}
    local obj=minetest.add_entity(spawn,"gta_police:cruiser")
    if not obj then return false end
    local ent=obj:get_luaentity()
    if ent then ent.target_name=name; ent.response_level=wanted or 1 end
    return true
end


function gta_police.spawn_cruiser_patrol(route_name,count)
    local route=gta_police.patrol_routes[route_name]
    if not route or #route<2 then return 0 end
    local total=math.max(1,math.min(tonumber(count) or 1,6))
    local spawned=0
    for i=1,total do
        local point=route[((i-1)%#route)+1]
        local obj=minetest.add_entity({x=point.x,y=point.y+1,z=point.z},"gta_police:cruiser")
        if obj then
            local ent=obj:get_luaentity()
            if ent then
                ent.patrol_route=route_name
                ent.patrol_index=(i%#route)+1
            end
            spawned=spawned+1
        end
    end
    return spawned
end
