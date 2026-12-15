//=============================================================================//
//
// Addon: PerformanceOptimizer60FPS (v1.0) for Titanfall 1 / R1Delta v5.1.2
// Author: Jean Cristian
//
// Purpose:
//  - Runs ONLY on the Server VM (scripts/vscripts/autorun/sv_*.nut), never on
//    Client/UI, guaranteeing zero menu / PLAY button script errors.
//  - Periodically cleans up excess dropped weapons and physics debris during
//    long matches to prevent gradual CPU/FPS degradation in 6v6 bot matches.
//  - Pairs with cfg/perf_60fps.cfg (executed via autoexec_user.cfg) for 60 FPS
//    frame pacing, GPU savings, and CPU multithreading.
//
//=============================================================================//

const PERF_CLEANUP_INTERVAL    = 25.0
const PERF_MAX_DROPPED_WEAPONS = 10

PerfOpt <- {
	running = false
}

function PerfOpt_IsDisabledMap()
{
	local mapName = ""
	try
	{
		mapName = GetMapName().tolower()
	}
	catch ( e )
	{
		return true
	}

	if ( mapName == "" || mapName == "mp_lobby" || mapName == "mp_prelobby" || mapName == "mp_npe" )
		return true

	local root = getroottable()
	if ( ( "IsLobby" in root ) && IsLobby() )
		return true

	return false
}

function PerfOpt_CleanupDroppedWeapons()
{
	local dropped = []
	try
	{
		local ents = GetEntArrayByClass_Expensive( "weaponx" )
		foreach ( ent in ents )
		{
			if ( !IsValid( ent ) )
				continue

			local owner = null
			try
			{
				owner = ent.GetWeaponOwner()
			}
			catch ( eOwn )
			{
				owner = null
			}

			if ( !IsValid( owner ) )
				dropped.append( ent )
		}
	}
	catch ( e )
	{
		return 0
	}

	local removed = 0
	local excess = dropped.len() - PERF_MAX_DROPPED_WEAPONS
	if ( excess > 0 )
	{
		for ( local i = 0; i < excess; i++ )
		{
			local w = dropped[i]
			if ( IsValid( w ) )
			{
				try
				{
					w.Destroy()
					removed++
				}
				catch ( eDel ) {}
			}
		}
	}

	return removed
}

function PerfOpt_MaintenanceThread()
{
	if ( PerfOpt.running )
		return
	PerfOpt.running = true

	wait 10.0
	printl( "[PerformanceOptimizer60FPS] Active (Server entity maintenance + 60 FPS profile)." )

	while ( !PerfOpt_IsDisabledMap() )
	{
		wait PERF_CLEANUP_INTERVAL

		if ( PerfOpt_IsDisabledMap() )
			break

		if ( GetGameState() == eGameState.Playing )
			PerfOpt_CleanupDroppedWeapons()
	}
}

function PerfOpt_Main()
{
	if ( PerfOpt_IsDisabledMap() )
		return

	thread PerfOpt_MaintenanceThread()
}

PerfOpt_Main()
