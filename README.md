# GTA Police v0.8 Ultimate

A **Luanti / Minetest Game mod** (worldmod), not a standalone game or application.

## Installation
1. Back up your world.
2. Extract this archive.
3. Put the `gta_police` folder in the world's `worldmods` directory.
4. Enable the mod for that world and restart Luanti.

## Included systems
- Six-level wanted system and HUD stars.
- Civilian witness detection and crime reporting.
- NPC-vs-NPC incident API for compatible NPC mods.
- Police officer dispatch, search behaviour, arrest and timed jail.
- Saved police stations and saved foot-patrol routes.
- Patrol, rapid response and tactical response officer types.
- Native police cruiser entity with A* node pathfinding, flashing red/blue light particles and a looping siren during pursuits.
- Saved-route police cruiser patrols (lights on, siren off).
- Optional external vehicle-mod adapter API for mods that expose their own vehicle controls.
- Emergency call API for mission, city and NPC mods.

## Setup commands
- `/gp_station_add <name>` — save a police station at your position (server privilege).
- `/gp_station_list` and `/gp_station_remove <name>`.
- `/gp_jail_set` and `/gp_jail_release [player]`.
- `/gp_patrol_add <route>` — add your current position as a patrol point.
- `/gp_patrol_spawn <route> [count]`, `/gp_patrol_list`, `/gp_patrol_clear <route>`.
- `/gp_cruiser_spawn [player]` — spawn a native pursuit cruiser (server privilege).
- `/gp_cruiser_patrol <route> [count]` — send native cruisers along a saved patrol route (server privilege).
- `/gp_vehicle_adapters` — list optional vehicle adapters.
- `/gp_call <incident>` — report an incident at your current location.
- `/gp_set <0-6>`, `/gp_crime <assault|property|weapon|trespass|major>`,
  `/gp_clear [player]`, `/wanted [player]`.

## Integration API
NPC mods can register civilians:
```lua
gta_police.register_civilian_entity("my_npcs:civilian", "my_npcs")
```

NPC mods can report NPC combat:
```lua
gta_police.report_npc_combat(civilian_object, aggressor_object, "assault")
```

Missions and city systems can report incidents:
```lua
gta_police.report_incident(pos, "robbery")
```

Optional vehicle mods can register a callback:
```lua
gta_police.register_vehicle_adapter("my_vehicle_mod", function(player, wanted_level)
    -- Use that vehicle mod's documented API to create and control a police vehicle.
end)
```

## Important technical notes
- The native cruiser is a Luanti entity included in this mod. It follows A* paths through walkable map nodes toward wanted players or saved patrol points; it does **not** guarantee strict road-only driving, traffic rules, player driving, or integration with every third-party car mod.
- The cruiser has a generated siren sound and red/blue flashing light particles.
- External vehicle adapters are optional and must be written for the exact installed vehicle mod. No undocumented vehicle API is assumed.
- NPC frameworks differ. Unrecognised NPCs must be registered or call the integration API.
- Police officers retain their own foot pursuit and arrest behaviour; the cruiser is a supporting pursuit unit.
- This archive has passed ZIP integrity checks and basic source-file checks, but it has not been launched inside your specific Luanti world. Back up your world and test in a copy first.


## License

This mod is distributed under the MIT License. See the `LICENSE` file.
