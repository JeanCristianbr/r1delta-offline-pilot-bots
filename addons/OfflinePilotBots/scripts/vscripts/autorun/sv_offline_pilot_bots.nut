//=============================================================================//
//
// Addon: OfflinePilotBots (v3.0) for Titanfall 1 / R1Delta v5.1.2
// Author: Jean Cristian
//
// Architecture:
//  - Runs ONLY on the Server VM (scripts/vscripts/autorun/sv_*.nut), never on
//    Client/UI, guaranteeing zero menu / PLAY button script errors.
//  - Patches MoveBotNearFirstPlayer (no-op) and GetPilotBotFlag (true) in-memory
//    and spreads newly spawned bots across distinct team spawnpoints as Pilots.
//  - Auto-spawns 5 allied Jean_Clone bots and 6 enemy AI_Pilot bots once the
//    match enters Playing state (after dropship intro), matching the human team.
//  - Two-rate Pilot & Titan AI:
//      * Every server frame (WaitFrame): lightweight velocity blending to counter
//        Source CGameMovement::Friction(), smooth air-control, smooth angular
//        interpolation (no jerky SnapEyeAngles), and soft boids separation.
//      * Throttled (staggered per bot): AI Nodegraph LOS-filtered navigation,
//        3-tier parkour obstacle/ledge/double-jump sensing, whisker wall
//        avoidance, combat targeting + burst fire, and Titanfall call-in/embark.
//
//=============================================================================//

const OB_ALLY_COUNT            = 5
const OB_ENEMY_COUNT           = 6
const OB_BOT_PREFIX            = "AI_Pilot_"

const OB_SCAN_INTERVAL         = 0.40
const OB_OBSTACLE_INTERVAL     = 0.12
const OB_TITAN_CHECK_INTERVAL  = 0.50

const OB_MAX_ENGAGE_DIST_PILOT = 1550.0
const OB_MAX_ENGAGE_DIST_TITAN = 2500.0

const OB_PILOT_RUN_SPEED       = 295.0
const OB_PILOT_COMBAT_SPEED    = 265.0
const OB_TITAN_RUN_SPEED       = 225.0
const OB_TITAN_COMBAT_SPEED    = 195.0

const OB_GROUND_ACCEL          = 18.0
const OB_AIR_ACCEL             = 5.5
const OB_PILOT_JUMP_Z          = 295.0
const OB_PILOT_DOUBLE_JUMP_Z   = 275.0
const OB_EMBARK_DIST           = 230.0

const OB_TITAN_FIRST_MIN       = 70.0
const OB_TITAN_FIRST_MAX       = 135.0
const OB_TITAN_COOLDOWN_MIN    = 85.0
const OB_TITAN_COOLDOWN_MAX    = 140.0

OfflineBots <- {
	patched = false
	spawnStarted = false
	supervisorRunning = false
	cachedSpawnPoints = null
	pilotWeapons = [
		"mp_weapon_rspn101",
		"mp_weapon_car",
		"mp_weapon_r97",
		"mp_weapon_hemlok",
		"mp_weapon_lmg"
	]
	hitscanWhitelist = {
		mp_weapon_rspn101 = true,
		mp_weapon_car = true,
		mp_weapon_r97 = true,
		mp_weapon_hemlok = true,
		mp_weapon_lmg = true,
		mp_weapon_g2 = true,
		mp_weapon_dmr = true,
		mp_weapon_shotgun = true,
		mp_weapon_sniper = true,
		mp_weapon_smart_pistol = true,
		mp_weapon_autopistol = true,
		mp_weapon_semipistol = true,
		mp_weapon_wingman = true,
		mp_titanweapon_xo16 = true,
		mp_titanweapon_minigun = true,
		mp_titanweapon_shotgun = true
	}
}

//-----------------------------------------------------------------------------
// Math helpers
//-----------------------------------------------------------------------------
function OfflineBots_Normalize( v )
{
	local len = sqrt( v.x * v.x + v.y * v.y + v.z * v.z )
	if ( len < 0.0001 )
		return Vector( 1.0, 0.0, 0.0 )
	return Vector( v.x / len, v.y / len, v.z / len )
}

function OfflineBots_Normalize2D( v )
{
	local len = sqrt( v.x * v.x + v.y * v.y )
	if ( len < 0.0001 )
		return Vector( 1.0, 0.0, 0.0 )
	return Vector( v.x / len, v.y / len, 0.0 )
}

function OfflineBots_Clamp( val, lo, hi )
{
	if ( val < lo )
		return lo
	if ( val > hi )
		return hi
	return val
}

function OfflineBots_WrapAngle( deg )
{
	while ( deg > 180.0 )
		deg -= 360.0
	while ( deg < -180.0 )
		deg += 360.0
	return deg
}

function OfflineBots_ApproachAngle( current, target, maxDelta )
{
	local diff = OfflineBots_WrapAngle( target - current )
	if ( diff > maxDelta )
		return OfflineBots_WrapAngle( current + maxDelta )
	if ( diff < -maxDelta )
		return OfflineBots_WrapAngle( current - maxDelta )
	return OfflineBots_WrapAngle( target )
}

function OfflineBots_Rotate2D( dir, deg )
{
	local rad = deg * 0.0174532925
	local c = cos( rad )
	local s = sin( rad )
	return Vector( dir.x * c - dir.y * s, dir.x * s + dir.y * c, 0.0 )
}

//-----------------------------------------------------------------------------
// Safety guards: never run in Lobby / Menu / Training
//-----------------------------------------------------------------------------
function OfflineBots_IsLobbyMap()
{
	local mapName = ""
	try
	{
		mapName = GetMapName().tolower()
	}
	catch ( e )
	{
		return false
	}

	if ( mapName == "mp_lobby" )
		return true

	local root = getroottable()
	if ( ( "IsLobby" in root ) && IsLobby() )
		return true

	return false
}

function OfflineBots_IsDisabledMap()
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

	if ( ( "IsTrainingLevel" in root ) && IsTrainingLevel() )
		return true

	return false
}

//-----------------------------------------------------------------------------
// Patch _base_gametype.nut functions cleanly in-memory (no file override!)
//  1. MoveBotNearFirstPlayer -> no-op so bots keep their normal team spawnpoint
//  2. GetPilotBotFlag        -> returns true so bots always spawn as Pilots
//-----------------------------------------------------------------------------
function OfflineBots_NoOpMoveBot( bot )
{
	// Intentionally left empty: prevents stacking bots next to player 0
}

function OfflineBots_AlwaysPilotBot()
{
	return true
}

function OfflineBots_InstallSpawnPatches()
{
	local root = getroottable()
	local count = 0

	if ( "MoveBotNearFirstPlayer" in root )
	{
		root.MoveBotNearFirstPlayer = OfflineBots_NoOpMoveBot
		count++
	}
	if ( "GetPilotBotFlag" in root )
	{
		root.GetPilotBotFlag = OfflineBots_AlwaysPilotBot
		count++
	}

	if ( "__fileScopes" in root )
	{
		foreach ( scopeName, scope in root.__fileScopes )
		{
			if ( type( scope ) != "table" )
				continue

			if ( scope.rawin( "MoveBotNearFirstPlayer" ) )
			{
				scope.MoveBotNearFirstPlayer = OfflineBots_NoOpMoveBot.bindenv( scope )
				count++
			}
			if ( scope.rawin( "GetPilotBotFlag" ) )
			{
				scope.GetPilotBotFlag = OfflineBots_AlwaysPilotBot.bindenv( scope )
				count++
			}
		}
	}

	try
	{
		FlagSet( "PilotBot" )
	}
	catch ( e ) {}

	if ( count > 0 && !OfflineBots.patched )
	{
		OfflineBots.patched = true
		printl( "[OfflinePilotBots] Installed spawn patches (spread team spawns + Pilot start)." )
	}
}

//-----------------------------------------------------------------------------
// Helper: detect the human player and count existing bots/humans
//-----------------------------------------------------------------------------
function OfflineBots_GetFirstHuman()
{
	local players = GetPlayerArray()
	foreach ( p in players )
	{
		if ( IsValid( p ) && !p.IsBot() )
		{
			local team = p.GetTeam()
			if ( team == TEAM_IMC || team == TEAM_MILITIA )
				return p
		}
	}
	return null
}

function OfflineBots_CountHumans()
{
	local n = 0
	foreach ( p in GetPlayerArray() )
	{
		if ( IsValid( p ) && !p.IsBot() )
			n++
	}
	return n
}

function OfflineBots_CountBotsOnTeam( team )
{
	local n = 0
	foreach ( p in GetPlayerArrayOfTeam( team ) )
	{
		if ( IsValid( p ) && p.IsBot() )
			n++
	}
	return n
}

function OfflineBots_ShouldAutoSpawn()
{
	local root = getroottable()
	if ( ( "IsPrivateMatch" in root ) && IsPrivateMatch() )
		return true

	// Also allow local listen server / solo offline matches (1 human player)
	if ( OfflineBots_CountHumans() == 1 )
		return true

	return false
}

//-----------------------------------------------------------------------------
// Spawn spreading: guarantees bots never spawn stacked on top of each other
//-----------------------------------------------------------------------------
function OfflineBots_GetHumanSpawnPoints()
{
	if ( OfflineBots.cachedSpawnPoints != null )
		return OfflineBots.cachedSpawnPoints

	local pts = []
	try
	{
		pts = GetEntArrayByClass_Expensive( "info_spawnpoint_human" )
	}
	catch ( e )
	{
		pts = []
	}

	if ( pts.len() == 0 )
	{
		try
		{
			pts = GetEntArrayByClass_Expensive( "info_spawnpoint_human_start" )
		}
		catch ( e )
		{
			pts = []
		}
	}

	OfflineBots.cachedSpawnPoints = pts
	return pts
}

function OfflineBots_IsOriginCrowded( origin, ignoreBot, minDist )
{
	local minDistSqr = minDist * minDist
	foreach ( p in GetPlayerArray() )
	{
		if ( !IsValid( p ) || p == ignoreBot || !IsAlive( p ) )
			continue

		if ( DistanceSqr( origin, p.GetOrigin() ) < minDistSqr )
			return true
	}
	return false
}

function OfflineBots_RelocateToSafeRespawn( bot )
{
	if ( !IsValid( bot ) || !IsAlive( bot ) || bot.IsTitan() )
		return

	local myTeam = bot.GetTeam()
	local enemyTeam = GetOtherTeam( myTeam )
	local lastDeath = ( "ob_lastDeathOrigin" in bot.s ) ? bot.s.ob_lastDeathOrigin : null

	// 1. Try native FindSpawnPoint() first (same safe logic used for human players)
	local chosenOrigin = null
	local chosenAngles = null
	try
	{
		local sp = FindSpawnPoint( bot, false )
		if ( IsValid( sp ) )
		{
			local spOrg = sp.GetOrigin()
			local farFromDeath = ( lastDeath == null || Distance( spOrg, lastDeath ) > 450.0 )
			if ( farFromDeath && !OfflineBots_IsOriginCrowded( spOrg, bot, 130.0 ) )
			{
				chosenOrigin = spOrg
				chosenAngles = sp.GetAngles()
			}
		}
	}
	catch ( e ) {}

	// 2. Fallback: score all map info_spawnpoint_human by distance from enemies & death spot
	if ( chosenOrigin == null )
	{
		local spawns = OfflineBots_GetHumanSpawnPoints()
		local enemies = GetPlayerArrayOfTeam( enemyTeam )
		local bestSp = null
		local bestScore = -1.0e20

		foreach ( sp in spawns )
		{
			if ( !IsValid( sp ) )
				continue

			local spOrg = sp.GetOrigin()
			if ( OfflineBots_IsOriginCrowded( spOrg, bot, 130.0 ) )
				continue

			// Find closest alive enemy distance
			local minEnemyDist = 4000.0
			foreach ( e in enemies )
			{
				if ( !IsValid( e ) || !IsAlive( e ) )
					continue
				local d = Distance( spOrg, e.GetOrigin() )
				if ( d < minEnemyDist )
					minEnemyDist = d
			}

			// Score: prefer points far from enemies (900..2600u), far from death spot, slight randomness
			local score = OfflineBots_Clamp( minEnemyDist, 0.0, 2200.0 ) + RandomFloat( 0.0, 450.0 )
			if ( minEnemyDist < 750.0 )
				score -= 2000.0
			if ( lastDeath != null && Distance( spOrg, lastDeath ) < 500.0 )
				score -= 1500.0
			if ( sp.GetTeam() == myTeam )
				score += 200.0

			if ( score > bestScore )
			{
				bestScore = score
				bestSp = sp
			}
		}

		if ( bestSp != null )
		{
			chosenOrigin = bestSp.GetOrigin()
			chosenAngles = bestSp.GetAngles()
		}
	}

	if ( chosenOrigin != null )
	{
		if ( chosenAngles == null )
			chosenAngles = Vector( 0.0, RandomFloat( -180.0, 180.0 ), 0.0 )
		chosenAngles.x = 0.0
		chosenAngles.z = 0.0

		bot.SetOrigin( chosenOrigin + Vector( 0.0, 0.0, 8.0 ) )
		bot.SetVelocity( Vector( 0.0, 0.0, 0.0 ) )
		bot.SnapEyeAngles( chosenAngles )
		return
	}

	// 3. Last resort: spread to a clear AI node if map has no info_spawnpoint_human
	try
	{
		local curOrg = bot.GetOrigin()
		local node = GetNearestNodeToPos( curOrg )
		if ( node >= 0 )
		{
			local neighbors = GetNeighborNodes( node, 24, HULL_HUMAN )
			foreach ( n in neighbors )
			{
				local nPos = GetNodePos( n, HULL_HUMAN )
				if ( !OfflineBots_IsOriginCrowded( nPos, bot, 130.0 ) )
				{
					bot.SetOrigin( nPos + Vector( 0.0, 0.0, 8.0 ) )
					bot.SetVelocity( Vector( 0.0, 0.0, 0.0 ) )
					return
				}
			}
		}
	}
	catch ( e ) {}
}

//-----------------------------------------------------------------------------
// Auto-spawner: waits until match is Playing (after intro), then spawns 6v6
//-----------------------------------------------------------------------------
function OfflineBots_AutoSpawnThread()
{
	if ( OfflineBots.spawnStarted )
		return
	OfflineBots.spawnStarted = true

	wait 1.0
	OfflineBots_InstallSpawnPatches()

	// Wait until a human player has joined IMC or Militia
	local human = null
	local waitLimit = Time() + 120.0
	while ( human == null && Time() < waitLimit )
	{
		if ( OfflineBots_IsDisabledMap() )
			return

		human = OfflineBots_GetFirstHuman()
		if ( human == null )
			wait 1.0
	}

	if ( human == null )
		return

	// Wait until match reaches Playing state so dropship/cinematic intro finishes cleanly
	while ( GetGameState() < eGameState.Playing )
	{
		if ( OfflineBots_IsDisabledMap() )
			return
		wait 0.5
	}

	// Brief settle delay after Playing starts
	wait 1.5

	if ( !OfflineBots_ShouldAutoSpawn() )
	{
		printl( "[OfflinePilotBots] Public/multi-human match detected; skipping auto-spawn." )
		return
	}

	human = OfflineBots_GetFirstHuman()
	if ( !IsValid( human ) )
		return

	local allyTeam = human.GetTeam()
	local enemyTeam = GetOtherTeam( allyTeam )

	// Ensure server bot settings & spawn patches are active
	OfflineBots_InstallSpawnPatches()
	ServerCommand( "sv_cheats 1" )
	ServerCommand( "bot_kick_on_death 0" )
	ServerCommand( "bot_randomize_loadout 1" )
	ServerCommand( "max_activity_mode 1" )
	wait 0.25

	local existingAllies = OfflineBots_CountBotsOnTeam( allyTeam )
	local existingEnemies = OfflineBots_CountBotsOnTeam( enemyTeam )

	printl( "[OfflinePilotBots] Auto-spawning 6v6 bots (Human team=" + allyTeam + ", Enemy team=" + enemyTeam + ")" )

	// Spawn allied bots (AI_Pilot_01..05)
	for ( local i = existingAllies + 1; i <= OB_ALLY_COUNT; i++ )
	{
		if ( OfflineBots_IsDisabledMap() )
			return
		local botName = format( "%s%02d", OB_BOT_PREFIX, i )
		ServerCommand( "bot_dummy -team " + allyTeam + " -name " + botName )
		wait 0.30
	}

	// Spawn enemy bots (AI_Pilot_06..11)
	for ( local j = existingEnemies + 1; j <= OB_ENEMY_COUNT; j++ )
	{
		if ( OfflineBots_IsDisabledMap() )
			return
		local botName = format( "%s%02d", OB_BOT_PREFIX, OB_ALLY_COUNT + j )
		ServerCommand( "bot_dummy -team " + enemyTeam + " -name " + botName )
		wait 0.30
	}

	printl( "[OfflinePilotBots] All 11 bots spawned as Pilots." )
}

//-----------------------------------------------------------------------------
// Supervisor: ensures every alive bot gets an AI thread (including respawns)
//-----------------------------------------------------------------------------
function OfflineBots_SupervisorThread()
{
	if ( OfflineBots.supervisorRunning )
		return
	OfflineBots.supervisorRunning = true

	wait 1.0
	OfflineBots_InstallSpawnPatches()

	local botIndexCounter = 0

	while ( true )
	{
		if ( OfflineBots_IsDisabledMap() )
			return

		foreach ( p in GetPlayerArray() )
		{
			if ( !IsValid( p ) || !p.IsBot() )
				continue

			if ( !( "ob_titanReadyTime" in p.s ) )
			{
				botIndexCounter++
				local stagger = ( botIndexCounter % 11 ) * 5.0
				p.s.ob_titanReadyTime <- Time() + RandomFloat( OB_TITAN_FIRST_MIN, OB_TITAN_FIRST_MAX ) + stagger
			}

			if ( IsAlive( p ) )
			{
				if ( !( "ob_aiActive" in p.s ) || !p.s.ob_aiActive )
				{
					p.s.ob_aiActive <- true
					thread OfflineBots_PilotThink( p )
				}
			}
		}

		wait 0.75
	}
}

//-----------------------------------------------------------------------------
// Weapon helper: ensures bot holds a weapon that fires cleanly via script
//-----------------------------------------------------------------------------
function OfflineBots_EnsureReliableWeapon( bot )
{
	local wep = bot.GetActiveWeapon()
	local isTitan = bot.IsTitan()

	if ( IsValid( wep ) )
	{
		local cls = wep.GetClassname()
		if ( cls in OfflineBots.hitscanWhitelist )
			return wep
	}

	try
	{
		local chosen = isTitan ? "mp_titanweapon_xo16" : OfflineBots.pilotWeapons[ RandomInt( OfflineBots.pilotWeapons.len() ) ]
		bot.GiveWeapon( chosen )
		bot.SwitchToWeapon( chosen )
		return bot.GetActiveWeapon()
	}
	catch ( e )
	{
		return wep
	}
}

//-----------------------------------------------------------------------------
// Navigation helper: LOS-filtered AI Nodegraph with 4-node loop prevention
//-----------------------------------------------------------------------------
function OfflineBots_NodeInHistory( node, history )
{
	foreach ( h in history )
	{
		if ( h == node )
			return true
	}
	return false
}

function OfflineBots_PickNextWaypoint( bot, currentPos, eyePos, headingDir, recentNodes, targetOrigin )
{
	local isTitan = bot.IsTitan()
	local hull = isTitan ? HULL_TITAN : HULL_HUMAN
	local nearestNode = -1

	try
	{
		nearestNode = GetNearestNodeToPos( currentPos )
	}
	catch ( e )
	{
		nearestNode = -1
	}

	if ( nearestNode < 0 )
		return null

	local neighbors = []
	try
	{
		neighbors = GetNeighborNodes( nearestNode, 16, hull )
	}
	catch ( e )
	{
		neighbors = []
	}

	if ( neighbors.len() == 0 )
		return null

	local maxVertDelta = isTitan ? 96.0 : 185.0
	local bestNode = -1
	local bestPos = null
	local bestScore = -1.0e20

	local fallbackNode = -1
	local fallbackPos = null

	local traceCount = 0

	foreach ( n in neighbors )
	{
		if ( n == nearestNode )
			continue

		local nPos = GetNodePos( n, hull )
		local delta = nPos - currentPos
		local dist2D = sqrt( delta.x * delta.x + delta.y * delta.y )
		if ( dist2D < 85.0 )
			continue

		local vertDelta = fabs( delta.z )
		if ( vertDelta > maxVertDelta )
			continue

		if ( fallbackNode < 0 )
		{
			fallbackNode = n
			fallbackPos = nPos
		}

		// Cap LOS checks per pick to stay lightweight
		if ( traceCount < 8 )
		{
			traceCount++
			local los = TraceLineSimple( eyePos, nPos + Vector( 0.0, 0.0, 48.0 ), bot )
			if ( los < 0.80 )
				continue
		}

		local dir2D = OfflineBots_Normalize2D( delta )
		local forwardDot = dir2D.x * headingDir.x + dir2D.y * headingDir.y

		// Score: reward forward flow, penalize revisiting recent nodes, add variety
		local score = forwardDot * 1.4 + RandomFloat( 0.0, 0.85 )
		if ( OfflineBots_NodeInHistory( n, recentNodes ) )
			score -= 3.5

		if ( dist2D > 160.0 && dist2D < 750.0 )
			score += 0.45

		// Bias toward macro goal (enemy or pet Titan) when available
		if ( targetOrigin != null )
		{
			local toGoal = OfflineBots_Normalize2D( targetOrigin - currentPos )
			local goalDot = dir2D.x * toGoal.x + dir2D.y * toGoal.y
			score += goalDot * 2.1
		}

		if ( score > bestScore )
		{
			bestScore = score
			bestNode = n
			bestPos = nPos
		}
	}

	if ( bestNode < 0 )
	{
		if ( fallbackNode < 0 )
			return null
		bestNode = fallbackNode
		bestPos = fallbackPos
	}

	return {
		node = bestNode,
		nearest = nearestNode,
		pos = bestPos
	}
}

//-----------------------------------------------------------------------------
// Target acquisition: Pilots, Titans, Grunts, Spectres (throttled per bot)
//-----------------------------------------------------------------------------
function OfflineBots_FindBestTarget( bot )
{
	local myTeam = bot.GetTeam()
	local enemyTeam = GetOtherTeam( myTeam )
	local myPos = bot.GetOrigin()
	local myEye = bot.EyePosition()
	local isTitan = bot.IsTitan()
	local maxDist = isTitan ? OB_MAX_ENGAGE_DIST_TITAN : OB_MAX_ENGAGE_DIST_PILOT
	local maxDistSqr = maxDist * maxDist

	local bestTarget = null
	local bestScore = 1.0e20

	// 1. Enemy Players (Pilots & Titans)
	foreach ( enemy in GetPlayerArrayOfTeam( enemyTeam ) )
	{
		if ( !IsValid( enemy ) || !IsAlive( enemy ) )
			continue

		local ePos = enemy.GetWorldSpaceCenter()
		local d2 = DistanceSqr( myPos, ePos )
		if ( d2 > maxDistSqr )
			continue

		local los = TraceLineSimple( myEye, ePos, bot )
		if ( los < 0.85 )
			continue

		local weight = enemy.IsTitan() ? ( isTitan ? 0.55 : 0.90 ) : 0.58
		local score = d2 * weight
		if ( score < bestScore )
		{
			bestScore = score
			bestTarget = enemy
		}
	}

	// 2. Enemy NPCs (Auto-Titans, Grunts, Spectres)
	local npcs = []
	try
	{
		npcs = GetNPCArrayEx( "any", enemyTeam, myPos, maxDist )
	}
	catch ( e )
	{
		npcs = []
	}

	local checked = 0
	foreach ( npc in npcs )
	{
		if ( !IsValid( npc ) || !IsAlive( npc ) )
			continue

		checked++
		if ( checked > 8 )
			break

		local nPos = npc.GetWorldSpaceCenter()
		local d2 = DistanceSqr( myPos, nPos )
		if ( d2 > maxDistSqr )
			continue

		local los = TraceLineSimple( myEye, nPos, bot )
		if ( los < 0.85 )
			continue

		local weight = npc.IsTitan() ? ( isTitan ? 0.65 : 1.05 ) : 1.15
		local score = d2 * weight
		if ( score < bestScore )
		{
			bestScore = score
			bestTarget = npc
		}
	}

	return bestTarget
}

//-----------------------------------------------------------------------------
// Soft separation vector so bots never clip through each other or clump
//-----------------------------------------------------------------------------
function OfflineBots_ComputeSeparation( bot, myOrigin, isTitan )
{
	local sepRadius = isTitan ? 165.0 : 76.0
	local sepRadiusSqr = sepRadius * sepRadius
	local pushX = 0.0
	local pushY = 0.0

	foreach ( other in GetPlayerArray() )
	{
		if ( !IsValid( other ) || other == bot || !IsAlive( other ) )
			continue

		local oPos = other.GetOrigin()
		local dx = myOrigin.x - oPos.x
		local dy = myOrigin.y - oPos.y
		local d2 = dx * dx + dy * dy
		if ( d2 > 1.0 && d2 < sepRadiusSqr )
		{
			local dist = sqrt( d2 )
			local strength = ( sepRadius - dist ) / sepRadius
			pushX += ( dx / dist ) * strength
			pushY += ( dy / dist ) * strength
		}
	}

	return Vector( pushX, pushY, 0.0 )
}

//-----------------------------------------------------------------------------
// Titanfall call-in & safe Titan embarkation
//-----------------------------------------------------------------------------
function OfflineBots_TryCallOrEmbarkTitan( bot )
{
	if ( bot.IsTitan() )
		return null

	local petTitan = bot.GetPetTitan()
	if ( IsValid( petTitan ) && IsAlive( petTitan ) )
	{
		local dropInProgress = ( "replacementDropInProgress" in bot.s ) && bot.s.replacementDropInProgress
		if ( !dropInProgress )
		{
			local dist = Distance( bot.GetOrigin(), petTitan.GetOrigin() )
			if ( dist <= OB_EMBARK_DIST )
			{
				try
				{
					local titanOrg = petTitan.GetOrigin()
					local titanAng = petTitan.GetAngles()
					titanAng.x = 0.0
					titanAng.z = 0.0

					PilotBecomesTitan( bot, petTitan )
					petTitan.Kill()

					bot.SetOrigin( titanOrg )
					bot.SnapEyeAngles( titanAng )

					local soul = bot.GetTitanSoul()
					if ( IsValid( soul ) )
						SetStanceStand( soul )

					bot.s.ob_titanReadyTime = Time() + RandomFloat( OB_TITAN_COOLDOWN_MIN, OB_TITAN_COOLDOWN_MAX )
					return null
				}
				catch ( e ) {}
			}
		}

		return petTitan.GetOrigin()
	}

	if ( GetGameState() == eGameState.Playing && Time() >= bot.s.ob_titanReadyTime )
	{
		local canCall = false
		try
		{
			canCall = IsReplacementTitanAvailable( bot )
		}
		catch ( e )
		{
			canCall = false
		}

		if ( canCall )
		{
			try
			{
				ClientCommand_ReplacementTitan( bot )
				bot.s.ob_titanReadyTime = Time() + 18.0
			}
			catch ( e )
			{
				bot.s.ob_titanReadyTime = Time() + 20.0
			}
		}
		else
		{
			bot.s.ob_titanReadyTime = Time() + 10.0
		}
	}

	return null
}

//-----------------------------------------------------------------------------
// Main per-bot AI loop: 60Hz smooth physics/aim + throttled tactical AI
//-----------------------------------------------------------------------------
function OfflineBots_PilotThink( bot )
{
	bot.s.ob_aiActive <- true

	OnThreadEnd(
		function() : ( bot )
		{
			if ( IsValid( bot ) )
			{
				if ( "ob_aiActive" in bot.s )
					bot.s.ob_aiActive = false
				try
				{
					bot.s.ob_lastDeathOrigin <- bot.GetOrigin()
				}
				catch ( e ) {}
			}
		}
	)

	bot.EndSignal( "OnDeath" )
	bot.EndSignal( "OnDestroy" )
	bot.EndSignal( "Disconnected" )

	// Immediately relocate bot to a proper safe map spawnpoint (stock _base_gametype
	// skips FindSpawnPoint for bots, which otherwise respawns them at their death spot!)
	wait 0.05
	if ( !IsValid( bot ) || !IsAlive( bot ) )
		return

	OfflineBots_RelocateToSafeRespawn( bot )
	OfflineBots_EnsureReliableWeapon( bot )

	local stagger = RandomFloat( 0.05, 0.35 )
	local startNow = Time()

	local currentTarget = null
	local targetVisible = false
	local targetAimPos = null
	local distToTarget = 0.0
	local titanGoalPos = null

	local nextScanTime = startNow + stagger
	local nextObstacleTime = startNow + stagger * 0.5
	local nextTitanCheckTime = startNow + 1.0 + stagger
	local nextFireTime = startNow + 0.8
	local reactionReadyTime = startNow + 0.8
	local lastTargetEnt = null
	local reloadUntil = 0.0
	local shotsFired = 0
	local burstRemaining = RandomInt( 3 ) + 2

	// Human aim sway (drifts gently around target instead of locking dead-center)
	local aimErrYaw = RandomFloat( -7.0, 7.0 )
	local aimErrPitch = RandomFloat( -4.0, 4.0 )
	local nextAimErrTime = startNow + RandomFloat( 0.6, 1.2 )

	local strafeDir = ( RandomInt( 2 ) == 0 ) ? 1.0 : -1.0
	local nextStrafeSwitch = startNow + RandomFloat( 1.2, 2.5 )
	local nextCombatJumpTime = startNow + RandomFloat( 2.0, 4.5 )
	local pendingDoubleJumpTime = 0.0
	local lastJumpTime = 0.0

	local waypointPos = null
	local recentNodes = []
	local waypointExpireTime = 0.0
	local avoidSteerDeg = 0.0
	local avoidUntil = 0.0

	local lastPosCheckTime = startNow
	local lastCheckedPos = bot.GetOrigin()

	local startAng = bot.EyeAngles()
	local curYaw = startAng.y
	local curPitch = 0.0
	local targetYaw = curYaw
	local targetPitch = 0.0

	local desiredDir = OfflineBots_Normalize2D( bot.GetForwardVector() )
	local desiredSpeed = OB_PILOT_RUN_SPEED
	local lastFrameTime = startNow

	while ( IsValid( bot ) && IsAlive( bot ) )
	{
		local now = Time()
		local dt = now - lastFrameTime
		lastFrameTime = now
		if ( dt <= 0.0 )
			dt = 0.0167
		else if ( dt > 0.1 )
			dt = 0.1

		// Do not move or shoot before match is live
		if ( GetGameState() < eGameState.Playing )
		{
			wait 0.25
			lastFrameTime = Time()
			continue
		}

		local isTitan = bot.IsTitan()
		local myOrigin = bot.GetOrigin()
		local myEye = bot.EyePosition()
		local onGround = bot.IsOnGround()

		// -----------------------------------------------------------------
		// A. Throttled Titanfall call-in & embark check (every 0.5s)
		// -----------------------------------------------------------------
		if ( now >= nextTitanCheckTime )
		{
			titanGoalPos = OfflineBots_TryCallOrEmbarkTitan( bot )
			nextTitanCheckTime = now + OB_TITAN_CHECK_INTERVAL
		}

		// -----------------------------------------------------------------
		// B. Throttled Target Scan & LOS verification (every 0.40s)
		// -----------------------------------------------------------------
		if ( now >= nextScanTime || ( currentTarget != null && ( !IsValid( currentTarget ) || !IsAlive( currentTarget ) ) ) )
		{
			currentTarget = OfflineBots_FindBestTarget( bot )
			nextScanTime = now + OB_SCAN_INTERVAL
		}

		targetVisible = false
		targetAimPos = null
		local hasValidTarget = IsValid( currentTarget ) && IsAlive( currentTarget )
		if ( hasValidTarget )
		{
			targetAimPos = currentTarget.GetWorldSpaceCenter()
			distToTarget = Distance( myOrigin, targetAimPos )
			local maxEngage = isTitan ? OB_MAX_ENGAGE_DIST_TITAN : OB_MAX_ENGAGE_DIST_PILOT
			if ( distToTarget <= maxEngage )
			{
				targetVisible = true
			}
			else
			{
				currentTarget = null
				hasValidTarget = false
			}
		}

		// -----------------------------------------------------------------
		// C. Anti-stuck check (every 1.4s)
		// -----------------------------------------------------------------
		if ( now - lastPosCheckTime >= 1.4 )
		{
			local movedDist = Distance( myOrigin, lastCheckedPos )
			lastCheckedPos = myOrigin
			lastPosCheckTime = now

			if ( movedDist < 48.0 )
			{
				waypointPos = null
				avoidSteerDeg = ( RandomInt( 2 ) == 0 ) ? 65.0 : -65.0
				avoidUntil = now + 0.65

				if ( !isTitan && onGround && now - lastJumpTime > 0.6 )
				{
					local v = bot.GetVelocity()
					bot.SetVelocity( Vector( v.x, v.y, OB_PILOT_JUMP_Z ) )
					lastJumpTime = now
				}
			}
		}

		// -----------------------------------------------------------------
		// D. Tactical Decision: Combat vs Patrol Navigation
		// -----------------------------------------------------------------
		local wantJump = false
		local turnRateDegPerSec = isTitan ? 210.0 : 340.0

		if ( targetVisible )
		{
			local targetIsHuman = currentTarget.IsPlayer() && !currentTarget.IsBot()

			// Human-like reaction delay when acquiring a new target
			if ( currentTarget != lastTargetEnt )
			{
				lastTargetEnt = currentTarget
				reactionReadyTime = now + ( targetIsHuman ? RandomFloat( 0.65, 1.15 ) : RandomFloat( 0.35, 0.65 ) )
				burstRemaining = RandomInt( 3 ) + 2
				nextAimErrTime = 0.0
			}

			// Refresh natural aim sway periodically so bots don't laser-lock center mass
			if ( now >= nextAimErrTime )
			{
				local errRange = targetIsHuman ? ( isTitan ? 5.5 : 9.5 ) : 3.5
				aimErrYaw = RandomFloat( -errRange, errRange )
				aimErrPitch = RandomFloat( -errRange * 0.55, errRange * 0.55 )
				nextAimErrTime = now + RandomFloat( 0.65, 1.25 )
			}

			local toTarget = targetAimPos - myEye
			local aimAng = toTarget.GetAngles()
			targetYaw = OfflineBots_WrapAngle( aimAng.y + aimErrYaw )
			targetPitch = OfflineBots_Clamp( OfflineBots_WrapAngle( aimAng.x + aimErrPitch ), -65.0, 65.0 )
			turnRateDegPerSec = isTitan ? 105.0 : 145.0

			if ( now >= nextStrafeSwitch )
			{
				strafeDir = -strafeDir
				nextStrafeSwitch = now + RandomFloat( 1.0, 2.3 )
			}

			local flatDir = OfflineBots_Normalize2D( toTarget )
			local rightDir = Vector( -flatDir.y, flatDir.x, 0.0 )
			local idealDist = isTitan ? 780.0 : 460.0
			local moveVec = rightDir * ( strafeDir * 0.80 )

			if ( distToTarget > idealDist + 160.0 )
				moveVec = moveVec + flatDir
			else if ( distToTarget < idealDist - 180.0 )
				moveVec = moveVec - flatDir * 0.75

			desiredDir = OfflineBots_Normalize2D( moveVec )
			desiredSpeed = isTitan ? OB_TITAN_COMBAT_SPEED : OB_PILOT_COMBAT_SPEED

			// Pilots jump-strafe occasionally in gunfights
			if ( !isTitan && onGround && now >= nextCombatJumpTime && now - lastJumpTime > 0.8 )
			{
				wantJump = true
				nextCombatJumpTime = now + RandomFloat( 2.4, 5.0 )
			}

			// Fire weapon in human-like short bursts with reaction time, sway, spread & reload
			if ( now >= reactionReadyTime && now >= nextFireTime && now >= reloadUntil )
			{
				local yawErr = fabs( OfflineBots_WrapAngle( targetYaw - curYaw ) )
				if ( yawErr < 22.0 && TraceLineSimple( myEye, targetAimPos, bot ) >= 0.85 )
				{
					local wep = OfflineBots_EnsureReliableWeapon( bot )
					if ( IsValid( wep ) )
					{
						// Extra spread when target is moving fast or airborne (rewards Titanfall parkour!)
						local targetSpeed = 0.0
						local targetAirborne = false
						try
						{
							local tVel = currentTarget.GetVelocity()
							targetSpeed = sqrt( tVel.x * tVel.x + tVel.y * tVel.y + tVel.z * tVel.z )
							if ( currentTarget.IsPlayer() && !currentTarget.IsOnGround() )
								targetAirborne = true
						}
						catch ( eVel ) {}

						local movePenalty = OfflineBots_Clamp( ( targetSpeed - 140.0 ) / 260.0, 0.0, 1.0 ) * 0.055
						if ( targetAirborne )
							movePenalty += 0.030

						local baseSpread = targetIsHuman ? ( isTitan ? 0.080 : 0.115 ) : ( isTitan ? 0.055 : 0.075 )
						local spreadAmt = baseSpread + movePenalty

						// Shoot along the bot's actual 3D eye direction (curPitch/curYaw with sway)
						local pitchRad = curPitch * 0.0174532925
						local yawRad = curYaw * 0.0174532925
						local cp = cos( pitchRad )
						local aimDir = Vector( cp * cos( yawRad ), cp * sin( yawRad ), -sin( pitchRad ) )
						local shootDir = aimDir + Vector(
							RandomFloat( -spreadAmt, spreadAmt ),
							RandomFloat( -spreadAmt, spreadAmt ),
							RandomFloat( -spreadAmt, spreadAmt )
						)
						shootDir = OfflineBots_Normalize( shootDir )

						local dmgType = isTitan ? ( damageTypes.LargeCaliber | DF_STOPS_TITAN_REGEN ) : damageTypes.Bullet

						try
						{
							try
							{
								wep.EmitWeaponNpcSound( LOUD_WEAPON_AI_SOUND_RADIUS_MP, 0.2 )
							}
							catch ( eSound ) {}

							wep.FireWeaponBullet( myEye, shootDir, 1, dmgType )
							shotsFired++
							burstRemaining--

							local clip = wep.GetWeaponPrimaryClipCount()
							if ( clip <= 1 )
								wep.SetWeaponPrimaryClipCount( isTitan ? 40 : 24 )

							local magLimit = isTitan ? 16 : 12
							if ( shotsFired >= magLimit )
							{
								shotsFired = 0
								burstRemaining = RandomInt( 3 ) + 2
								reloadUntil = now + RandomFloat( 2.0, 2.8 )
							}
							else if ( burstRemaining <= 0 )
							{
								burstRemaining = RandomInt( 3 ) + 2
								nextFireTime = now + RandomFloat( 0.65, 1.25 )
							}
							else
							{
								nextFireTime = now + ( isTitan ? 0.30 : 0.21 )
							}
						}
						catch ( e )
						{
							try
							{
								local fb = isTitan ? "mp_titanweapon_xo16" : "mp_weapon_rspn101"
								bot.GiveWeapon( fb )
								bot.SwitchToWeapon( fb )
							}
							catch ( e2 ) {}
							nextFireTime = now + 0.50
						}
					}
				}
			}
		}
		else
		{
			lastTargetEnt = null
			// Patrol / Navigate using LOS-filtered AI Nodegraph
			local macroGoal = titanGoalPos
			if ( macroGoal == null && hasValidTarget )
				macroGoal = targetAimPos

			if ( waypointPos == null || now >= waypointExpireTime || Distance( myOrigin, waypointPos ) < 95.0 )
			{
				local nextWp = OfflineBots_PickNextWaypoint( bot, myOrigin, myEye, desiredDir, recentNodes, macroGoal )
				if ( nextWp != null )
				{
					recentNodes.append( nextWp.nearest )
					if ( recentNodes.len() > 4 )
						recentNodes.remove( 0 )

					waypointPos = nextWp.pos
					waypointExpireTime = now + 5.5
				}
				else if ( macroGoal != null )
				{
					waypointPos = macroGoal
					waypointExpireTime = now + 3.0
				}
				else
				{
					local randDir = OfflineBots_Rotate2D( desiredDir, RandomFloat( -55.0, 55.0 ) )
					waypointPos = myOrigin + randDir * 420.0
					waypointExpireTime = now + 2.5
				}
			}

			local toWp = waypointPos - myOrigin
			local flatWp = OfflineBots_Normalize2D( toWp )

			if ( now < avoidUntil && avoidSteerDeg != 0.0 )
				flatWp = OfflineBots_Rotate2D( flatWp, avoidSteerDeg )

			desiredDir = flatWp
			desiredSpeed = isTitan ? OB_TITAN_RUN_SPEED : OB_PILOT_RUN_SPEED

			local wpAng = flatWp.GetAngles()
			targetYaw = wpAng.y
			targetPitch = 0.0
		}

		// -----------------------------------------------------------------
		// E. Throttled 3-tier Parkour & Whisker Wall Avoidance (every 0.12s)
		// -----------------------------------------------------------------
		if ( now >= nextObstacleTime )
		{
			nextObstacleTime = now + OB_OBSTACLE_INTERVAL

			local probeDist = isTitan ? 95.0 : 68.0
			local lowStart = myOrigin + Vector( 0.0, 0.0, 28.0 )
			local lowFrac = TraceLineSimple( lowStart, lowStart + desiredDir * probeDist, bot )

			if ( lowFrac < 0.95 )
			{
				local midStart = myOrigin + Vector( 0.0, 0.0, 66.0 )
				local midFrac = TraceLineSimple( midStart, midStart + desiredDir * ( probeDist + 16.0 ), bot )

				if ( !isTitan && midFrac >= 0.90 && onGround && now - lastJumpTime > 0.45 )
				{
					// Low obstacle (crate/railing/barricade): vault with a smooth jump
					wantJump = true
				}
				else if ( !isTitan && midFrac < 0.90 )
				{
					local highStart = myOrigin + Vector( 0.0, 0.0, 128.0 )
					local highFrac = TraceLineSimple( highStart, highStart + desiredDir * ( probeDist + 24.0 ), bot )

					if ( highFrac >= 0.90 && onGround && now - lastJumpTime > 0.75 )
					{
						// Climbable ledge/roof: jump + scheduled double-jump
						wantJump = true
						pendingDoubleJumpTime = now + 0.26
					}
					else
					{
						// Tall wall: check left/right whiskers and steer smoothly around it
						local leftDir = OfflineBots_Rotate2D( desiredDir, 45.0 )
						local rightDir = OfflineBots_Rotate2D( desiredDir, -45.0 )
						local leftFrac = TraceLineSimple( midStart, midStart + leftDir * 110.0, bot )
						local rightFrac = TraceLineSimple( midStart, midStart + rightDir * 110.0, bot )

						if ( leftFrac > rightFrac + 0.1 )
							avoidSteerDeg = 52.0
						else if ( rightFrac > leftFrac + 0.1 )
							avoidSteerDeg = -52.0
						else
							avoidSteerDeg = ( RandomInt( 2 ) == 0 ) ? 75.0 : -75.0

						avoidUntil = now + 0.55
						if ( leftFrac < 0.45 && rightFrac < 0.45 )
							waypointPos = null
					}
				}
				else if ( isTitan )
				{
					// Titan steers around wall or picks a new waypoint
					local leftDir = OfflineBots_Rotate2D( desiredDir, 48.0 )
					local rightDir = OfflineBots_Rotate2D( desiredDir, -48.0 )
					local leftFrac = TraceLineSimple( midStart, midStart + leftDir * 140.0, bot )
					local rightFrac = TraceLineSimple( midStart, midStart + rightDir * 140.0, bot )
					avoidSteerDeg = ( leftFrac >= rightFrac ) ? 55.0 : -55.0
					avoidUntil = now + 0.65
					if ( leftFrac < 0.4 && rightFrac < 0.4 )
						waypointPos = null
				}
			}
		}

		// -----------------------------------------------------------------
		// F. Every-Frame Smooth Separation, Velocity & Aim (60Hz, zero stutter)
		// -----------------------------------------------------------------
		local sep = OfflineBots_ComputeSeparation( bot, myOrigin, isTitan )
		local finalDir = OfflineBots_Normalize2D( Vector( desiredDir.x + sep.x * 1.15, desiredDir.y + sep.y * 1.15, 0.0 ) )

		local curVel = bot.GetVelocity()
		local targetVx = finalDir.x * desiredSpeed
		local targetVy = finalDir.y * desiredSpeed

		local accelRate = onGround ? OB_GROUND_ACCEL : OB_AIR_ACCEL
		local blend = OfflineBots_Clamp( accelRate * dt, 0.0, 1.0 )
		local newVx = curVel.x + ( targetVx - curVel.x ) * blend
		local newVy = curVel.y + ( targetVy - curVel.y ) * blend
		local newVz = curVel.z

		if ( wantJump && !isTitan && onGround )
		{
			newVz = OB_PILOT_JUMP_Z
			lastJumpTime = now
		}
		else if ( !isTitan && pendingDoubleJumpTime > 0.0 && now >= pendingDoubleJumpTime )
		{
			pendingDoubleJumpTime = 0.0
			if ( !onGround )
			{
				newVz = OB_PILOT_DOUBLE_JUMP_Z
				newVx = finalDir.x * ( desiredSpeed * 0.95 )
				newVy = finalDir.y * ( desiredSpeed * 0.95 )
			}
		}

		bot.SetVelocity( Vector( newVx, newVy, newVz ) )

		// Smooth eye angle interpolation (no sudden snapping or twitching)
		local maxTurn = turnRateDegPerSec * dt
		curYaw = OfflineBots_ApproachAngle( curYaw, targetYaw, maxTurn )
		curPitch = OfflineBots_ApproachAngle( curPitch, targetPitch, maxTurn * 0.75 )
		bot.SnapEyeAngles( Vector( curPitch, curYaw, 0.0 ) )

		WaitFrame()
	}
}

//-----------------------------------------------------------------------------
// Private Match Lobby Presence: shows AI_Pilot_01..11 in the 6v6 lobby roster
//-----------------------------------------------------------------------------
function OfflineBots_IsInSoloPrivateLobby()
{
	local root = getroottable()
	if ( !( "IsPrivateMatch" in root ) || !IsPrivateMatch() )
		return false

	if ( "GetLobbyType" in root )
	{
		try
		{
			if ( GetLobbyType() != "game" )
				return false
		}
		catch ( e )
		{
			return false
		}
	}

	if ( OfflineBots_CountHumans() != 1 )
		return false

	return true
}

function OfflineBots_KickAllLobbyBots()
{
	foreach ( p in GetPlayerArray() )
	{
		if ( IsValid( p ) && p.IsBot() )
		{
			try
			{
				ServerCommand( "kickid " + p.GetUserId() )
			}
			catch ( e ) {}
		}
	}
}

function OfflineBots_BalanceLobbyBots( humanTeam )
{
	local enemyTeam = GetOtherTeam( humanTeam )
	local allyBots = []
	local enemyBots = []

	foreach ( p in GetPlayerArray() )
	{
		if ( !IsValid( p ) || !p.IsBot() )
			continue

		local t = p.GetTeam()
		if ( t == humanTeam )
			allyBots.append( p )
		else if ( t == enemyTeam )
			enemyBots.append( p )
	}

	// If human switched teams (making 6 ally bots vs 5 enemy bots), move 1 bot over
	if ( allyBots.len() > OB_ALLY_COUNT && enemyBots.len() < OB_ENEMY_COUNT )
	{
		local moveBot = allyBots[ allyBots.len() - 1 ]
		try
		{
			moveBot.SetTeam( enemyTeam )
		}
		catch ( e ) {}
	}
}

function OfflineBots_PrivateLobbyThread()
{
	wait 1.5

	local lobbyBotsSpawned = false

	while ( OfflineBots_IsLobbyMap() )
	{
		if ( OfflineBots_IsInSoloPrivateLobby() )
		{
			local human = OfflineBots_GetFirstHuman()
			if ( IsValid( human ) )
			{
				local allyTeam = human.GetTeam()
				local enemyTeam = GetOtherTeam( allyTeam )

				if ( !lobbyBotsSpawned )
				{
					local existingAllies = OfflineBots_CountBotsOnTeam( allyTeam )
					local existingEnemies = OfflineBots_CountBotsOnTeam( enemyTeam )

					if ( existingAllies < OB_ALLY_COUNT || existingEnemies < OB_ENEMY_COUNT )
					{
						ServerCommand( "sv_cheats 1" )
						wait 0.15

						printl( "[OfflinePilotBots] Populating Private Match lobby with AI_Pilot_01..11." )

						for ( local i = existingAllies + 1; i <= OB_ALLY_COUNT; i++ )
						{
							if ( !OfflineBots_IsInSoloPrivateLobby() )
								break
							local botName = format( "%s%02d", OB_BOT_PREFIX, i )
							ServerCommand( "bot_dummy -team " + allyTeam + " -name " + botName )
							wait 0.15
						}

						for ( local j = existingEnemies + 1; j <= OB_ENEMY_COUNT; j++ )
						{
							if ( !OfflineBots_IsInSoloPrivateLobby() )
								break
							local botName = format( "%s%02d", OB_BOT_PREFIX, OB_ALLY_COUNT + j )
							ServerCommand( "bot_dummy -team " + enemyTeam + " -name " + botName )
							wait 0.15
						}
					}

					lobbyBotsSpawned = true
				}
				else
				{
					OfflineBots_BalanceLobbyBots( allyTeam )
				}
			}
		}
		else if ( lobbyBotsSpawned )
		{
			// Left Private Match (or another human joined): clean up lobby bots
			OfflineBots_KickAllLobbyBots()
			lobbyBotsSpawned = false
		}

		wait 1.0
	}
}

//-----------------------------------------------------------------------------
// Entrypoint: executed automatically by R1Delta server autorun
//-----------------------------------------------------------------------------
function OfflineBots_Main()
{
	if ( OfflineBots_IsLobbyMap() )
	{
		thread OfflineBots_PrivateLobbyThread()
		return
	}

	if ( OfflineBots_IsDisabledMap() )
		return

	OfflineBots_InstallSpawnPatches()
	thread OfflineBots_SupervisorThread()
	thread OfflineBots_AutoSpawnThread()
}

OfflineBots_Main()
