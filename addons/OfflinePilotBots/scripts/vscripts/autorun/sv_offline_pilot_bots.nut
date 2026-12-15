//=============================================================================//
//
// Addon: OfflinePilotBots (v5.0 - Native Movement Engine Edition)
// Target: Titanfall 1 / R1Delta v5.1.2+
// Author: Jean Cristian (@JeanCristianbr)
//
// Architecture:
//  - 100% pure Server-Side VScript (scripts/vscripts/autorun/sv_*.nut).
//    No .exe installer, no injected DLLs, zero Client/UI script edits.
//  - Uses R1Delta v5.1.2 Native Movement API v3 (Movement_Register /
//    Movement_Enable) to feed real forward/side/button inputs directly into
//    CGameMovement::PlayerMove() for every bot (with automatic 60Hz fallback):
//      * Real native Titanfall Wallrun + Wall-Jump (full animation & audio!).
//      * Real native Mantle completion (holds forward while Move_IsMantling()
//        so bots climb cleanly onto ledges/roofs and NEVER hang stuck!).
//      * Real native Sprint, Jump, Double-Jump, Stairs, and Titan Walk/Dash.
//  - Private Match Lobby Presence: auto-fills solo Private Match lobbies with
//    Corpsenia_AI_01..11 (6v6) and auto-rebalances on team switch.
//  - Prematch Dropship Intro (with visible weapons) + native FindSpawnPoint()
//    safe respawns after death.
//  - Bulletproof Doomed Titan Ejection (SafeTitanEject): ejects even while
//    being rodeoed (launches the rodeoing Pilot sky-high via ThrowRiderIntoAir),
//    never leaves immortal or sideways Titans, and awards proper kill credit.
//  - Full Tactical AI: Stim, Cloak, Frag/EMP Grenades, Anti-Titan Sidewinder
//    SMR, self-preservation retreat under 48% HP, top-priority Titan embark,
//    NextBot-style cross-map routing (strict HULL_TITAN for Titans), 5s enemy
//    chasing, and Epilogue Evac Ship runs.
//
//=============================================================================//

const OB_ALLY_COUNT            = 5
const OB_ENEMY_COUNT           = 6
const OB_BOT_PREFIX            = "Corpsenia_AI_"
const OB_MOVE_PROGRAM_NAME     = "corpsenia.bot_driver"
const OB_IN_SPEED              = 131072 // (1 << 17) Source Engine sprint button

const OB_SCAN_INTERVAL         = 0.38
const OB_OBSTACLE_INTERVAL     = 0.12
const OB_TITAN_CHECK_INTERVAL  = 0.45

const OB_MAX_ENGAGE_DIST_PILOT = 1850.0
const OB_MAX_ENGAGE_DIST_TITAN = 2750.0

// Fallback speeds if Movement API v3 is unavailable on an older R1Delta build
const OB_PILOT_RUN_SPEED       = 315.0
const OB_PILOT_STIM_SPEED      = 385.0
const OB_PILOT_COMBAT_SPEED    = 285.0
const OB_TITAN_RUN_SPEED       = 265.0
const OB_TITAN_COMBAT_SPEED    = 225.0
const OB_GROUND_ACCEL          = 18.0
const OB_AIR_ACCEL             = 5.8
const OB_PILOT_JUMP_Z          = 295.0
const OB_PILOT_DOUBLE_JUMP_Z   = 280.0
const OB_EMBARK_DIST           = 320.0

const OB_TITAN_FIRST_MIN       = 65.0
const OB_TITAN_FIRST_MAX       = 125.0
const OB_TITAN_COOLDOWN_MIN    = 80.0
const OB_TITAN_COOLDOWN_MAX    = 135.0

OfflineBots <- {
	patched = false
	spawnStarted = false
	supervisorRunning = false
	moveProgramReady = false
	cachedSpawnPoints = null
	cachedHardpoints = null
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
// R1Delta Movement API v3 Program: feeds real CUserCmd inputs into CGameMovement
//-----------------------------------------------------------------------------
::OfflineBots_MoveProgramSource <- @"
if ( Move_GetPhase() == MOVE_SETUP && Move_IsAlive() )
{
	local p = Move_GetPlayer();
	if ( IsValid( p ) && p.IsBot() && ( ""ob_cmd"" in p.s ) )
	{
		local c = p.s.ob_cmd;
		if ( c.active )
		{
			local isTitan = Move_IsTitan();
			local maxSpd = Move_GetMaxSpeed();
			if ( maxSpd <= 0.0 )
				maxSpd = isTitan ? 260.0 : 320.0;

			// 1. Native Mantle Handling: hold forward so the engine completes the
			//    climb onto the roof; if blocked > 1.2s, back-jump cleanly off!
			if ( Move_IsMantling() )
			{
				c.mantleTicks++;
				if ( c.mantleTicks > 72 )
				{
					Move_SetForwardSpeed( -maxSpd );
					Move_SetSideSpeed( 0.0 );
					Move_SetOldButtons( Move_GetOldButtons() & ~MOVE_BUTTON_JUMP );
					Move_SetButtons( MOVE_BUTTON_BACK | MOVE_BUTTON_JUMP );
				}
				else
				{
					Move_SetForwardSpeed( maxSpd );
					Move_SetSideSpeed( 0.0 );
					Move_SetButtons( MOVE_BUTTON_FORWARD );
				}
			}
			else
			{
				c.mantleTicks = 0;

				// 2. Native Forward/Side Input Projection
				Move_SetForwardSpeed( c.fwd * maxSpd );
				Move_SetSideSpeed( c.side * maxSpd );

				local btns = c.buttons;
				if ( !isTitan && c.sprint && c.fwd > 0.65 )
				{
					Move_SetSprintAllowed( true );
					btns = btns | 131072; // IN_SPEED
				}

				// 3. Edge-Triggered Jump / Double-Jump / Wall-Jump / Titan Dash
				if ( c.wantJump )
				{
					Move_SetOldButtons( Move_GetOldButtons() & ~MOVE_BUTTON_JUMP );
					btns = btns | MOVE_BUTTON_JUMP;
					c.wantJump = false;
				}
				else
				{
					btns = btns & ~MOVE_BUTTON_JUMP;
				}

				Move_SetButtons( btns );
			}
		}
	}
}
"

function OfflineBots_RegisterMoveProgram()
{
	if ( OfflineBots.moveProgramReady )
		return true

	local root = getroottable()
	if ( !( "Movement_Register" in root ) || !( "Movement_Enable" in root ) )
		return false

	try
	{
		if ( ( "Movement_GetApiVersion" in root ) && Movement_GetApiVersion() < 3 )
			return false

		Movement_Register( OB_MOVE_PROGRAM_NAME, ::OfflineBots_MoveProgramSource, 0, "" )
		OfflineBots.moveProgramReady = true
		printl( "[OfflinePilotBots] Registered native Movement API v3 bot driver (" + OB_MOVE_PROGRAM_NAME + ")." )
		return true
	}
	catch ( e )
	{
		printl( "[OfflinePilotBots] Movement API v3 unavailable, using 60Hz velocity fallback: " + e )
		return false
	}
}

function OfflineBots_EnableNativeMoveForBot( bot )
{
	if ( !IsValid( bot ) || !bot.IsBot() )
		return false

	if ( !OfflineBots_RegisterMoveProgram() )
		return false

	try
	{
		if ( Movement_IsEnabled( bot, OB_MOVE_PROGRAM_NAME ) )
			return true

		// If another movement program (e.g. R2 slide_grapple) took the bot slot, release it first
		if ( Movement_IsEnabled( bot, "" ) )
			Movement_Disable( bot )

		Movement_Enable( bot, OB_MOVE_PROGRAM_NAME )
		return Movement_IsEnabled( bot, OB_MOVE_PROGRAM_NAME )
	}
	catch ( e )
	{
		return false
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
// Safety guards: detect Lobby / Menu / Training / Cinematic Intro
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

function OfflineBots_IsInCinematicIntro( bot )
{
	try
	{
		if ( HasCinematicFlag( bot, CE_FLAG_INTRO ) )
			return true
		if ( HasCinematicFlag( bot, CE_FLAG_CLASSIC_MP_SPAWNING ) )
			return true
		if ( HasCinematicFlag( bot, CE_FLAG_WAVE_SPAWNING ) )
			return true
	}
	catch ( e ) {}
	return false
}

//-----------------------------------------------------------------------------
// Patch _base_gametype.nut functions cleanly in-memory (no file override!)
//-----------------------------------------------------------------------------
function OfflineBots_NoOpMoveBot( bot )
{
	// Prevents stacking bots next to player 0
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

	try { FlagSet( "PilotBot" ) } catch ( e ) {}

	if ( count > 0 && !OfflineBots.patched )
	{
		OfflineBots.patched = true
		printl( "[OfflinePilotBots] v5.0 patches installed (Native Movement API v3 + dropship intro + safe respawns)." )
	}
}

//-----------------------------------------------------------------------------
// Player & team helpers
//-----------------------------------------------------------------------------
function OfflineBots_GetFirstHuman()
{
	foreach ( p in GetPlayerArray() )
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

	if ( OfflineBots_CountHumans() == 1 )
		return true

	return false
}

//-----------------------------------------------------------------------------
// Safe map respawning (fixes stock bug where bots respawn at death origin)
//-----------------------------------------------------------------------------
function OfflineBots_GetHumanSpawnPoints()
{
	if ( OfflineBots.cachedSpawnPoints != null )
		return OfflineBots.cachedSpawnPoints

	local pts = []
	try { pts = GetEntArrayByClass_Expensive( "info_spawnpoint_human" ) } catch ( e ) { pts = [] }
	if ( pts.len() == 0 )
		try { pts = GetEntArrayByClass_Expensive( "info_spawnpoint_human_start" ) } catch ( e2 ) { pts = [] }

	OfflineBots.cachedSpawnPoints = pts
	return pts
}

function OfflineBots_GetHardpoints()
{
	if ( OfflineBots.cachedHardpoints != null )
		return OfflineBots.cachedHardpoints

	local pts = []
	try { pts = GetEntArrayByClass_Expensive( "info_hardpoint" ) } catch ( e ) { pts = [] }

	OfflineBots.cachedHardpoints = pts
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

	if ( OfflineBots_IsInCinematicIntro( bot ) )
		return

	local myTeam = bot.GetTeam()
	local enemyTeam = GetOtherTeam( myTeam )
	local lastDeath = ( "ob_lastDeathOrigin" in bot.s ) ? bot.s.ob_lastDeathOrigin : null

	local chosenOrigin = null
	local chosenAngles = null

	// 1. Try native FindSpawnPoint() first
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

	// 2. Fallback: score all map spawnpoints far from enemies & last death spot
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

			local minEnemyDist = 4000.0
			foreach ( e in enemies )
			{
				if ( !IsValid( e ) || !IsAlive( e ) )
					continue
				local d = Distance( spOrg, e.GetOrigin() )
				if ( d < minEnemyDist )
					minEnemyDist = d
			}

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

	// 3. Last resort: clear AI node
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
// Auto-spawner: spawns early in Prematch so bots ride the intro dropship!
//-----------------------------------------------------------------------------
function OfflineBots_AutoSpawnThread()
{
	if ( OfflineBots.spawnStarted )
		return
	OfflineBots.spawnStarted = true

	wait 0.5
	OfflineBots_InstallSpawnPatches()
	OfflineBots_RegisterMoveProgram()

	local human = null
	local waitLimit = Time() + 120.0
	while ( human == null && Time() < waitLimit )
	{
		if ( OfflineBots_IsDisabledMap() )
			return

		human = OfflineBots_GetFirstHuman()
		if ( human == null )
			wait 0.4
	}

	if ( human == null )
		return

	while ( GetGameState() < eGameState.Prematch )
	{
		if ( OfflineBots_IsDisabledMap() )
			return
		wait 0.2
	}

	wait 0.4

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

	OfflineBots_InstallSpawnPatches()
	ServerCommand( "sv_cheats 1" )
	ServerCommand( "bot_kick_on_death 0" )
	ServerCommand( "bot_randomize_loadout 1" )
	ServerCommand( "max_activity_mode 1" )
	wait 0.15

	local existingAllies = OfflineBots_CountBotsOnTeam( allyTeam )
	local existingEnemies = OfflineBots_CountBotsOnTeam( enemyTeam )

	printl( "[OfflinePilotBots] Spawning 6v6 Corpsenia_AI bots for dropship intro (Human team=" + allyTeam + ", Enemy team=" + enemyTeam + ")" )

	for ( local i = existingAllies + 1; i <= OB_ALLY_COUNT; i++ )
	{
		if ( OfflineBots_IsDisabledMap() )
			return
		local botName = format( "%s%02d", OB_BOT_PREFIX, i )
		ServerCommand( "bot_dummy -team " + allyTeam + " -name " + botName )
		wait 0.10
	}

	for ( local j = existingEnemies + 1; j <= OB_ENEMY_COUNT; j++ )
	{
		if ( OfflineBots_IsDisabledMap() )
			return
		local botName = format( "%s%02d", OB_BOT_PREFIX, OB_ALLY_COUNT + j )
		ServerCommand( "bot_dummy -team " + enemyTeam + " -name " + botName )
		wait 0.10
	}

	printl( "[OfflinePilotBots] All 11 bots spawned as Pilots." )
}

//-----------------------------------------------------------------------------
// Supervisor: ensures every alive bot gets an AI thread & native movement hook
//-----------------------------------------------------------------------------
function OfflineBots_SupervisorThread()
{
	if ( OfflineBots.supervisorRunning )
		return
	OfflineBots.supervisorRunning = true

	wait 0.8
	OfflineBots_InstallSpawnPatches()
	OfflineBots_RegisterMoveProgram()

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
				local stagger = ( botIndexCounter % 11 ) * 4.5
				p.s.ob_titanReadyTime <- Time() + RandomFloat( OB_TITAN_FIRST_MIN, OB_TITAN_FIRST_MAX ) + stagger
				p.s.ob_tacticalKit <- ( botIndexCounter % 2 == 0 ) ? "stim" : "cloak"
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

		wait 0.65
	}
}

//-----------------------------------------------------------------------------
// Weapon helpers: Primary Hitscan, Anti-Titan SMR, and Frag/EMP Grenades
//-----------------------------------------------------------------------------
function OfflineBots_EnsurePrimaryWeapon( bot )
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

function OfflineBots_EnsureAntiTitanWeapon( bot )
{
	if ( bot.IsTitan() )
		return OfflineBots_EnsurePrimaryWeapon( bot )

	local wep = bot.GetActiveWeapon()
	if ( IsValid( wep ) && wep.GetClassname() == "mp_weapon_smr" )
		return wep

	try
	{
		bot.GiveWeapon( "mp_weapon_smr" )
		bot.SwitchToWeapon( "mp_weapon_smr" )
		return bot.GetActiveWeapon()
	}
	catch ( e )
	{
		return OfflineBots_EnsurePrimaryWeapon( bot )
	}
}

function OfflineBots_TryThrowGrenade( bot, myEye, targetPos )
{
	if ( bot.IsTitan() )
		return false

	local offhand = null
	try { offhand = bot.GetOffhandWeapon( 0 ) } catch ( e ) { offhand = null }
	if ( !IsValid( offhand ) )
		return false

	local offCls = ""
	try { offCls = offhand.GetClassname() } catch ( eCls ) { return false }
	if ( offCls != "mp_weapon_frag_grenade" && offCls != "mp_weapon_grenade_emp" )
		return false

	local delta = targetPos - myEye
	local dist = sqrt( delta.x * delta.x + delta.y * delta.y + delta.z * delta.z )
	if ( dist < 260.0 || dist > 980.0 )
		return false

	local flatDir = OfflineBots_Normalize2D( delta )
	local speed = OfflineBots_Clamp( dist * 1.15, 550.0, 1050.0 )
	local lobVel = Vector( flatDir.x * speed, flatDir.y * speed, 240.0 + OfflineBots_Clamp( delta.z * 0.45, -80.0, 220.0 ) )

	try
	{
		offhand.FireWeaponGrenade(
			myEye + flatDir * 24.0,
			lobVel,
			Vector( 0.0, 0.0, 0.0 ),
			2.3,
			damageTypes.Explosive,
			damageTypes.Explosive,
			PROJECTILE_NOT_PREDICTED,
			false,
			false
		)
		try { offhand.EmitWeaponSound( "Weapon_FragGrenade_Throw" ) } catch ( eS ) {}
		return true
	}
	catch ( e )
	{
		return false
	}
}

//-----------------------------------------------------------------------------
// Macro map objective: Evac Ship in Epilogue, Hardpoints, Enemies, Cross-Map Node
//-----------------------------------------------------------------------------
function OfflineBots_PickMacroObjective( bot, myOrigin )
{
	local myTeam = bot.GetTeam()
	local enemyTeam = GetOtherTeam( myTeam )

	// 1. Epilogue Evac Ship
	try
	{
		if ( GetGameState() == eGameState.Epilogue )
		{
			if ( ( "evacNode" in level ) && IsValid( level.evacNode ) )
				return level.evacNode.GetOrigin()
			if ( ( "evacship" in level ) && IsValid( level.evacship ) )
				return level.evacship.GetOrigin()
		}
	}
	catch ( e ) {}

	// 2. Hardpoints
	local hps = OfflineBots_GetHardpoints()
	if ( hps.len() > 0 && RandomInt( 100 ) < 55 )
	{
		local hp = hps[ RandomInt( hps.len() ) ]
		if ( IsValid( hp ) )
			return hp.GetOrigin()
	}

	// 3. Roam toward an active enemy player on the map
	local aliveEnemies = []
	foreach ( e in GetPlayerArrayOfTeam( enemyTeam ) )
	{
		if ( IsValid( e ) && IsAlive( e ) )
			aliveEnemies.append( e )
	}

	if ( aliveEnemies.len() > 0 && RandomInt( 100 ) < 75 )
	{
		local pick = aliveEnemies[ RandomInt( aliveEnemies.len() ) ]
		return pick.GetOrigin()
	}

	// 4. Random distant AI node across the map (strict hull match!)
	try
	{
		local totalNodes = GetNodeCount()
		if ( totalNodes > 10 )
		{
			local hull = bot.IsTitan() ? HULL_TITAN : HULL_HUMAN
			for ( local attempt = 0; attempt < 6; attempt++ )
			{
				local rn = RandomInt( totalNodes )
				local rPos = GetNodePos( rn, hull )
				if ( Distance( myOrigin, rPos ) > 950.0 )
					return rPos
			}
		}
	}
	catch ( eN ) {}

	return null
}

//-----------------------------------------------------------------------------
// Navigation helper: LOS-filtered AI Nodegraph (strict hull for Titans)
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

	try { nearestNode = GetNearestNodeToPos( currentPos ) } catch ( e ) { nearestNode = -1 }
	if ( nearestNode < 0 )
		return null

	local neighbors = []
	try { neighbors = GetNeighborNodes( nearestNode, 20, hull ) } catch ( e ) { neighbors = [] }
	if ( neighbors.len() == 0 )
		return null

	local maxVertDelta = isTitan ? 96.0 : 225.0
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
		if ( dist2D < 90.0 )
			continue

		if ( fabs( delta.z ) > maxVertDelta )
			continue

		if ( fallbackNode < 0 )
		{
			fallbackNode = n
			fallbackPos = nPos
		}

		if ( traceCount < 8 )
		{
			traceCount++
			local los = TraceLineSimple( eyePos, nPos + Vector( 0.0, 0.0, 48.0 ), bot )
			if ( los < 0.78 )
				continue
		}

		local dir2D = OfflineBots_Normalize2D( delta )
		local forwardDot = dir2D.x * headingDir.x + dir2D.y * headingDir.y

		local score = forwardDot * 1.35 + RandomFloat( 0.0, 0.85 )
		if ( OfflineBots_NodeInHistory( n, recentNodes ) )
			score -= 3.8

		if ( dist2D > 180.0 && dist2D < 850.0 )
			score += 0.45

		if ( !isTitan && delta.z > 32.0 && delta.z < 180.0 && !OfflineBots_NodeInHistory( n, recentNodes ) )
			score += 0.35

		if ( targetOrigin != null )
		{
			local curGoalDist = Distance( currentPos, targetOrigin )
			local nodeGoalDist = Distance( nPos, targetOrigin )
			local progress = ( curGoalDist - nodeGoalDist ) / 220.0
			score += OfflineBots_Clamp( progress, -2.5, 3.5 )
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
// Target acquisition: Pilots, Titans, Grunts, Spectres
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

		local weight = enemy.IsTitan() ? ( isTitan ? 0.52 : 0.78 ) : 0.56
		local score = d2 * weight
		if ( score < bestScore )
		{
			bestScore = score
			bestTarget = enemy
		}
	}

	local npcs = []
	try { npcs = GetNPCArrayEx( "any", enemyTeam, myPos, maxDist ) } catch ( e ) { npcs = [] }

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

		local weight = npc.IsTitan() ? ( isTitan ? 0.62 : 0.90 ) : 1.15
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
// Soft separation vector so bots never clip through each other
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
// Titanfall call-in & safe Titan embarkation (never calls Anim_Stop on Titans!)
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

					bot.SetOrigin( titanOrg + Vector( 0.0, 0.0, 4.0 ) )
					bot.SnapEyeAngles( Vector( 0.0, titanAng.y, 0.0 ) )
					bot.SetVelocity( Vector( 0.0, 0.0, 0.0 ) )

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
		try { canCall = IsReplacementTitanAvailable( bot ) } catch ( e ) { canCall = false }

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
// Bulletproof Doomed Titan Ejection — works EVEN DURING RODEO!
//  - Launches any rodeoing Pilot sky-high via ThrowRiderIntoAir() (just like
//    authentic Titanfall 1!), launches the bot Pilot up, explodes the upright
//    leftover Titan cleanly with proper kill credit, and cleans up corpses.
//-----------------------------------------------------------------------------
function OfflineBots_ExplodeLeftoverTitan( leftoverTitan, attacker, inflictor )
{
	if ( !IsValid( leftoverTitan ) )
		return

	wait 0.15

	if ( IsValid( leftoverTitan ) && IsAlive( leftoverTitan ) )
	{
		try { leftoverTitan.ClearInvulnerable() } catch ( eI ) {}
		try
		{
			local ang = leftoverTitan.GetAngles()
			leftoverTitan.SetAngles( Vector( 0.0, ang.y, 0.0 ) )
			leftoverTitan.Die( attacker, inflictor, { scriptType = damageTypes.TitanEjectExplosion, damageSourceId = eDamageSourceId.titan_explosion } )
		}
		catch ( eDie ) {}
	}

	wait 1.8
	if ( IsValid( leftoverTitan ) )
	{
		try { leftoverTitan.Destroy() } catch ( eDes ) {}
	}
}

function OfflineBots_SafeTitanEject( bot )
{
	if ( !IsValid( bot ) || !IsAlive( bot ) || !bot.IsTitan() )
		return false

	try
	{
		local origin = bot.GetOrigin()
		local eyeAng = bot.EyeAngles()
		local soul = bot.GetTitanSoul()
		local attacker = null
		local inflictor = null
		local rider = null

		if ( IsValid( soul ) )
		{
			try { rider = soul.GetRiderEnt() } catch ( eR1 ) { rider = null }
			if ( "lastAttackInfo" in soul )
			{
				if ( "attacker" in soul.lastAttackInfo )
					attacker = soul.lastAttackInfo.attacker
				if ( "inflictor" in soul.lastAttackInfo )
					inflictor = soul.lastAttackInfo.inflictor
			}
		}
		if ( !IsValid( rider ) )
		{
			try { rider = GetPlayerRodeoing( bot ) } catch ( eR2 ) { rider = null }
		}

		try { EmitSoundAtPosition( origin, "Titan_Eject_PilotLaunch_3P" ) } catch ( eS ) {}

		local leftoverTitan = CreateTitanFromPlayer( bot )
		TitanBecomesPilot( bot, leftoverTitan )

		try { bot.ClearInvulnerable() } catch ( eI1 ) {}

		// Launch rodeoing Pilot (human or bot) sky-high just like real Titanfall 1!
		if ( IsValid( rider ) && IsAlive( rider ) )
		{
			try { thread TemporarilyNonSolidPlayer( rider ) } catch ( eNS1 ) {}
			try { thread TemporarilyNonSolidPlayer( bot ) } catch ( eNS2 ) {}

			if ( rider.IsPlayer() )
			{
				local ejectAngles = Vector( 270.0, eyeAng.y, 0.0 )
				local thrown = false
				try
				{
					if ( IsValid( leftoverTitan ) )
					{
						ThrowRiderIntoAir( rider, origin, leftoverTitan, ejectAngles, 1550.0, true )
						thrown = true
					}
				}
				catch ( eThr ) { thrown = false }

				if ( !thrown )
				{
					try { rider.Signal( "RodeoOver" ) } catch ( eSig ) {}
					try { Rodeo_Detach( rider ) } catch ( eDet ) {}
					try { rider.ClearParent() } catch ( ePar ) {}
					rider.SetOrigin( origin + Vector( 0.0, 0.0, 175.0 ) )
					rider.SetVelocity( Vector( RandomFloat( -140.0, 140.0 ), RandomFloat( -140.0, 140.0 ), 1450.0 ) )
				}
			}
			else
			{
				try { rider.Die( leftoverTitan, leftoverTitan, { scriptType = DF_SPECTRE_GIB, damageSourceId = eDamageSourceId.titan_explosion } ) } catch ( eNpcR ) {}
			}
		}

		// Launch the ejecting bot Pilot sky-high
		bot.SetOrigin( origin + Vector( 0.0, 0.0, 150.0 ) )
		bot.SetVelocity( Vector( RandomFloat( -200.0, 200.0 ), RandomFloat( -200.0, 200.0 ), 1450.0 ) )

		if ( IsValid( leftoverTitan ) )
			thread OfflineBots_ExplodeLeftoverTitan( leftoverTitan, attacker, inflictor )

		return true
	}
	catch ( e )
	{
		try { bot.ClearInvulnerable() } catch ( e2 ) {}
		return false
	}
}

//-----------------------------------------------------------------------------
// Main per-bot AI loop: Native Movement API v3 (60Hz) + Full Tactical AI
//-----------------------------------------------------------------------------
function OfflineBots_PilotThink( bot )
{
	bot.s.ob_aiActive <- true
	bot.s.ob_cmd <- {
		active = false,
		fwd = 0.0,
		side = 0.0,
		buttons = 0,
		sprint = true,
		wantJump = false,
		mantleTicks = 0
	}

	OnThreadEnd(
		function() : ( bot )
		{
			if ( IsValid( bot ) )
			{
				if ( "ob_aiActive" in bot.s )
					bot.s.ob_aiActive = false
				if ( "ob_cmd" in bot.s )
					bot.s.ob_cmd.active = false
				try { bot.s.ob_lastDeathOrigin <- bot.GetOrigin() } catch ( e ) {}
			}
		}
	)

	bot.EndSignal( "OnDeath" )
	bot.EndSignal( "OnDestroy" )
	bot.EndSignal( "Disconnected" )

	// Hold visible weapon right away (including inside intro dropship!)
	OfflineBots_EnsurePrimaryWeapon( bot )

	// Wait silently while riding the intro dropship
	while ( IsValid( bot ) && IsAlive( bot ) && ( GetGameState() < eGameState.Playing || OfflineBots_IsInCinematicIntro( bot ) ) )
	{
		wait 0.15
	}

	if ( !IsValid( bot ) || !IsAlive( bot ) )
		return

	// Relocate via native FindSpawnPoint() on respawns after death (or stacked spawns)
	local isRespawnAfterDeath = ( "ob_lastDeathOrigin" in bot.s )
	if ( isRespawnAfterDeath || OfflineBots_IsOriginCrowded( bot.GetOrigin(), bot, 95.0 ) )
	{
		wait 0.05
		if ( !IsValid( bot ) || !IsAlive( bot ) )
			return
		OfflineBots_RelocateToSafeRespawn( bot )
	}

	// Enable R1Delta v5.1.2 Native Movement API v3 driver on this bot!
	local useNativeMove = OfflineBots_EnableNativeMoveForBot( bot )
	OfflineBots_EnsurePrimaryWeapon( bot )

	local stagger = RandomFloat( 0.05, 0.35 )
	local startNow = Time()

	local currentTarget = null
	local targetVisible = false
	local targetAimPos = null
	local distToTarget = 0.0
	local lastKnownEnemyPos = null
	local chaseUntil = 0.0
	local titanGoalPos = null
	local macroObjectivePos = null
	local nextMacroPickTime = startNow + RandomFloat( 1.0, 3.0 )

	local nextScanTime = startNow + stagger
	local nextObstacleTime = startNow + stagger * 0.5
	local nextTitanCheckTime = startNow + 1.0 + stagger
	local nextFireTime = startNow + 0.5
	local reactionReadyTime = startNow + 0.5
	local lastTargetEnt = null
	local reloadUntil = 0.0
	local shotsFired = 0
	local burstRemaining = RandomInt( 3 ) + 3

	local nextAbilityTime = startNow + RandomFloat( 4.0, 10.0 )
	local stimUntil = 0.0
	local nextGrenadeTime = startNow + RandomFloat( 6.0, 14.0 )
	local nextTitanDashTime = startNow + RandomFloat( 3.0, 6.0 )
	local doomedEjectTime = 0.0

	local aimErrYaw = RandomFloat( -4.5, 4.5 )
	local aimErrPitch = RandomFloat( -2.5, 2.5 )
	local nextAimErrTime = startNow + RandomFloat( 0.5, 1.0 )

	local strafeDir = ( RandomInt( 2 ) == 0 ) ? 1.0 : -1.0
	local nextStrafeSwitch = startNow + RandomFloat( 1.2, 2.5 )
	local nextCombatJumpTime = startNow + RandomFloat( 1.8, 4.0 )
	local pendingDoubleJumpTime = 0.0
	local lastJumpTime = 0.0

	// Native Wallrun helper state (steers toward side wall + triggers native wall-jump!)
	local wallrunApproachUntil = 0.0
	local wallrunApproachDir = Vector( 1.0, 0.0, 0.0 )
	local nativeWallrunStartTime = 0.0
	local nextWallrunTime = startNow + RandomFloat( 1.5, 3.5 )
	local wallHitStreak = 0

	local retreatUntil = 0.0
	local retreatDir = Vector( 1.0, 0.0, 0.0 )

	local waypointPos = null
	local recentNodes = []
	local waypointExpireTime = 0.0
	local avoidSteerDeg = 0.0
	local avoidUntil = 0.0

	local lastPosCheckTime = startNow
	local lastCheckedPos = bot.GetOrigin()
	local stuckCycles = 0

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

		if ( GetGameState() < eGameState.Playing || OfflineBots_IsInCinematicIntro( bot ) )
		{
			bot.s.ob_cmd.active = false
			wait 0.20
			lastFrameTime = Time()
			continue
		}

		// Re-verify native driver stays attached if available
		if ( !useNativeMove && OfflineBots.moveProgramReady )
			useNativeMove = OfflineBots_EnableNativeMoveForBot( bot )

		local isTitan = bot.IsTitan()
		local myOrigin = bot.GetOrigin()
		local myEye = bot.EyePosition()
		local onGround = bot.IsOnGround()

		local nativeWallrunning = false
		local nativeMantling = false
		if ( !isTitan )
		{
			try { nativeWallrunning = bot.IsWallRunning() } catch ( eWR ) {}
			try { nativeMantling = bot.IsMantling() } catch ( eM ) {}
		}

		// -----------------------------------------------------------------
		// A. Doomed Titan Ejection (SafeTitanEject — works EVEN during Rodeo!)
		// -----------------------------------------------------------------
		if ( isTitan )
		{
			local isDoomed = false
			try { isDoomed = bot.GetDoomedState() } catch ( eD ) { isDoomed = false }

			if ( isDoomed )
			{
				if ( doomedEjectTime <= 0.0 )
					doomedEjectTime = now + RandomFloat( 0.65, 1.35 )
				else if ( now >= doomedEjectTime )
				{
					doomedEjectTime = now + 8.0
					bot.s.ob_cmd.active = false
					OfflineBots_SafeTitanEject( bot )
					WaitFrame()
					continue
				}
			}
			else
			{
				doomedEjectTime = 0.0
			}
		}
		else
		{
			doomedEjectTime = 0.0
		}

		// -----------------------------------------------------------------
		// B. Throttled Titanfall call-in & embark check (0.45s)
		// -----------------------------------------------------------------
		if ( now >= nextTitanCheckTime )
		{
			titanGoalPos = OfflineBots_TryCallOrEmbarkTitan( bot )
			nextTitanCheckTime = now + OB_TITAN_CHECK_INTERVAL
		}

		// -----------------------------------------------------------------
		// C. Throttled Target Scan & Last-Known-Position tracking (0.38s)
		// -----------------------------------------------------------------
		if ( now >= nextScanTime || ( currentTarget != null && ( !IsValid( currentTarget ) || !IsAlive( currentTarget ) ) ) )
		{
			local prevTarget = currentTarget
			currentTarget = OfflineBots_FindBestTarget( bot )
			nextScanTime = now + OB_SCAN_INTERVAL

			if ( currentTarget == null && IsValid( prevTarget ) && IsAlive( prevTarget ) )
			{
				lastKnownEnemyPos = prevTarget.GetOrigin()
				chaseUntil = now + 5.0
			}
		}

		targetVisible = false
		targetAimPos = null
		local targetIsTitan = false
		local hasValidTarget = IsValid( currentTarget ) && IsAlive( currentTarget )
		if ( hasValidTarget )
		{
			targetAimPos = currentTarget.GetWorldSpaceCenter()
			distToTarget = Distance( myOrigin, targetAimPos )
			targetIsTitan = currentTarget.IsTitan()
			local maxEngage = isTitan ? OB_MAX_ENGAGE_DIST_TITAN : OB_MAX_ENGAGE_DIST_PILOT
			if ( distToTarget <= maxEngage )
			{
				targetVisible = true
				lastKnownEnemyPos = currentTarget.GetOrigin()
				chaseUntil = now + 5.0
			}
			else
			{
				currentTarget = null
				hasValidTarget = false
			}
		}

		// -----------------------------------------------------------------
		// D. Self-Preservation & Pilot Tactical Abilities (Stim / Cloak)
		// -----------------------------------------------------------------
		local hp = bot.GetHealth()
		local maxHp = bot.GetMaxHealth()
		local criticalHp = ( !isTitan && maxHp > 0 && hp < maxHp * 0.48 )
		local lowHp = ( !isTitan && maxHp > 0 && hp < maxHp * 0.78 )

		if ( criticalHp && targetVisible && now >= retreatUntil )
		{
			retreatUntil = now + RandomFloat( 2.2, 3.4 )
			local away = OfflineBots_Normalize2D( myOrigin - targetAimPos )
			local side = Vector( -away.y * strafeDir, away.x * strafeDir, 0.0 )
			retreatDir = OfflineBots_Normalize2D( away * 0.8 + side * 0.5 )
			waypointPos = myOrigin + retreatDir * 420.0
			waypointExpireTime = now + 2.5
		}

		if ( !isTitan && now >= nextAbilityTime )
		{
			local kit = ( "ob_tacticalKit" in bot.s ) ? bot.s.ob_tacticalKit : "stim"
			local rushingTitan = ( titanGoalPos != null )

			if ( criticalHp || lowHp || rushingTitan || ( targetVisible && ( targetIsTitan || distToTarget < 700.0 ) ) )
			{
				if ( kit == "stim" )
				{
					try
					{
						StimPlayer( bot, 5.5 )
						stimUntil = now + 5.5
						nextAbilityTime = now + RandomFloat( 14.0, 20.0 )
					}
					catch ( eSt ) { nextAbilityTime = now + 15.0 }
				}
				else
				{
					try
					{
						EnableCloak( bot, 6.5 )
						nextAbilityTime = now + RandomFloat( 16.0, 23.0 )
					}
					catch ( eCl ) { nextAbilityTime = now + 15.0 }
				}
			}
		}

		// -----------------------------------------------------------------
		// E. Universal Anti-Stuck Recovery (every 1.2s, strict hull safety)
		// -----------------------------------------------------------------
		local wantJump = false
		local wantTitanDash = false

		if ( now - lastPosCheckTime >= 1.2 )
		{
			local movedDist = Distance( myOrigin, lastCheckedPos )
			lastCheckedPos = myOrigin
			lastPosCheckTime = now

			if ( movedDist < 55.0 )
			{
				stuckCycles++
				wallrunApproachUntil = 0.0
				wallHitStreak = 0
				waypointPos = null

				if ( stuckCycles >= 2 )
				{
					stuckCycles = 0
					local hull = isTitan ? HULL_TITAN : HULL_HUMAN
					local minEscapeDist = isTitan ? 180.0 : 140.0
					local maxEscapeDist = isTitan ? 560.0 : 420.0
					local relocated = false

					// Never call Anim_Stop() on Titans and never place Titans on HULL_HUMAN nodes!
					if ( !isTitan && !nativeMantling )
						try { bot.Anim_Stop() } catch ( eA ) {}

					try
					{
						local nearest = GetNearestNodeToPos( myOrigin )
						if ( nearest >= 0 )
						{
							local nbs = GetNeighborNodes( nearest, 24, hull )
							local bestEscape = null
							local bestDist = 0.0
							foreach ( nb in nbs )
							{
								if ( nb == nearest )
									continue
								local nbPos = GetNodePos( nb, hull )
								local d = Distance( myOrigin, nbPos )
								if ( d >= minEscapeDist && d <= maxEscapeDist && !OfflineBots_IsOriginCrowded( nbPos, bot, isTitan ? 180.0 : 80.0 ) )
								{
									if ( d > bestDist )
									{
										bestDist = d
										bestEscape = nbPos
									}
								}
							}

							if ( bestEscape != null )
							{
								bot.SetOrigin( bestEscape + Vector( 0.0, 0.0, 14.0 ) )
								bot.SetVelocity( Vector( 0.0, 0.0, 0.0 ) )
								relocated = true
							}
						}
					}
					catch ( eRel ) {}

					if ( !relocated && !isTitan )
						wantJump = true

					macroObjectivePos = OfflineBots_PickMacroObjective( bot, bot.GetOrigin() )
					nextMacroPickTime = now + RandomFloat( 7.0, 11.0 )
					recentNodes = []
				}
				else
				{
					local probeOrigin = myOrigin + Vector( 0.0, 0.0, 44.0 )
					local bestOpenDir = OfflineBots_Rotate2D( desiredDir, 135.0 )
					local bestOpenFrac = -1.0
					local testAngles = [ 90.0, -90.0, 135.0, -135.0, 180.0 ]
					foreach ( ang in testAngles )
					{
						local d = OfflineBots_Rotate2D( desiredDir, ang )
						local frac = TraceLineSimple( probeOrigin, probeOrigin + d * 180.0, bot )
						if ( frac > bestOpenFrac )
						{
							bestOpenFrac = frac
							bestOpenDir = d
						}
					}

					waypointPos = myOrigin + bestOpenDir * 320.0
					waypointExpireTime = now + 2.0
					avoidSteerDeg = 0.0
					avoidUntil = 0.0
					if ( !isTitan && onGround )
						wantJump = true
				}
			}
			else
			{
				stuckCycles = 0
			}
		}

		// -----------------------------------------------------------------
		// F. Tactical Decision: Titan Embark Priority > Survival > Combat > Patrol
		// -----------------------------------------------------------------
		local turnRateDegPerSec = isTitan ? 190.0 : 340.0
		local pilotBaseRun = ( now < stimUntil ) ? OB_PILOT_STIM_SPEED : OB_PILOT_RUN_SPEED
		local wantSprint = true

		local prioritizeTitanEmbark = ( !isTitan && titanGoalPos != null )
		local isRetreating = ( !isTitan && now < retreatUntil && !prioritizeTitanEmbark )
		local engageInCombat = ( targetVisible && !isRetreating && ( !prioritizeTitanEmbark || distToTarget < 380.0 ) )

		if ( engageInCombat )
		{
			wantSprint = false
			local targetIsHuman = currentTarget.IsPlayer() && !currentTarget.IsBot()

			if ( currentTarget != lastTargetEnt )
			{
				lastTargetEnt = currentTarget
				reactionReadyTime = now + ( targetIsHuman ? RandomFloat( 0.38, 0.72 ) : RandomFloat( 0.22, 0.45 ) )
				burstRemaining = RandomInt( 3 ) + 3
				nextAimErrTime = 0.0
			}

			if ( now >= nextAimErrTime )
			{
				local errRange = targetIsHuman ? ( isTitan ? 4.0 : 5.5 ) : 2.8
				aimErrYaw = RandomFloat( -errRange, errRange )
				aimErrPitch = RandomFloat( -errRange * 0.55, errRange * 0.55 )
				nextAimErrTime = now + RandomFloat( 0.55, 1.05 )
			}

			local toTarget = targetAimPos - myEye
			local aimAng = toTarget.GetAngles()
			targetYaw = OfflineBots_WrapAngle( aimAng.y + aimErrYaw )
			targetPitch = OfflineBots_Clamp( OfflineBots_WrapAngle( aimAng.x + aimErrPitch ), -65.0, 65.0 )
			turnRateDegPerSec = isTitan ? 145.0 : 225.0

			if ( now >= nextStrafeSwitch )
			{
				strafeDir = -strafeDir
				nextStrafeSwitch = now + RandomFloat( 0.9, 2.1 )
			}

			local flatDir = OfflineBots_Normalize2D( toTarget )
			local rightDir = Vector( -flatDir.y, flatDir.x, 0.0 )
			local idealDist = isTitan ? 760.0 : ( targetIsTitan ? 950.0 : 440.0 )
			local moveVec = rightDir * ( strafeDir * 0.85 )

			if ( distToTarget > idealDist + 160.0 )
				moveVec = moveVec + flatDir
			else if ( distToTarget < idealDist - 180.0 )
				moveVec = moveVec - flatDir * 0.85

			desiredDir = OfflineBots_Normalize2D( moveVec )
			desiredSpeed = isTitan ? OB_TITAN_COMBAT_SPEED : ( ( now < stimUntil ) ? OB_PILOT_STIM_SPEED : OB_PILOT_COMBAT_SPEED )

			if ( !isTitan && onGround && now >= nextCombatJumpTime && now - lastJumpTime > 0.75 )
			{
				wantJump = true
				nextCombatJumpTime = now + RandomFloat( 1.9, 4.2 )
			}

			if ( isTitan && onGround && now >= nextTitanDashTime && distToTarget < 1400.0 )
			{
				wantTitanDash = true
				nextTitanDashTime = now + RandomFloat( 4.5, 7.8 )
			}

			if ( !isTitan && now >= nextGrenadeTime && now >= reactionReadyTime && distToTarget >= 300.0 && distToTarget <= 920.0 )
			{
				if ( OfflineBots_TryThrowGrenade( bot, myEye, targetAimPos ) )
					nextGrenadeTime = now + RandomFloat( 12.0, 19.0 )
				else
					nextGrenadeTime = now + 5.0
			}

			// Fire weapon (Anti-Titan SMR vs Titans, Primary Hitscan vs Pilots/NPCs)
			if ( now >= reactionReadyTime && now >= nextFireTime && now >= reloadUntil )
			{
				local yawErr = fabs( OfflineBots_WrapAngle( targetYaw - curYaw ) )
				if ( yawErr < 20.0 && TraceLineSimple( myEye, targetAimPos, bot ) >= 0.85 )
				{
					local useAntiTitan = ( !isTitan && targetIsTitan )
					local wep = useAntiTitan ? OfflineBots_EnsureAntiTitanWeapon( bot ) : OfflineBots_EnsurePrimaryWeapon( bot )

					if ( IsValid( wep ) )
					{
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

						local movePenalty = OfflineBots_Clamp( ( targetSpeed - 150.0 ) / 280.0, 0.0, 1.0 ) * 0.045
						if ( targetAirborne )
							movePenalty += 0.022

						local baseSpread = targetIsHuman ? ( isTitan ? 0.052 : 0.072 ) : ( isTitan ? 0.038 : 0.055 )
						local spreadAmt = baseSpread + movePenalty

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

						try
						{
							try { wep.EmitWeaponNpcSound( LOUD_WEAPON_AI_SOUND_RADIUS_MP, 0.2 ) } catch ( eSound ) {}

							if ( useAntiTitan && wep.GetClassname() == "mp_weapon_smr" )
							{
								wep.FireWeaponMissile(
									myEye + aimDir * 24.0,
									shootDir,
									2800.0,
									DF_GIB | DF_EXPLOSION,
									DF_GIB | DF_EXPLOSION,
									false,
									PROJECTILE_NOT_PREDICTED
								)
								try { wep.EmitWeaponSound( "Weapon_ARL.Single" ) } catch ( eS2 ) {}
							}
							else
							{
								local dmgType = isTitan ? ( damageTypes.LargeCaliber | DF_STOPS_TITAN_REGEN ) : damageTypes.Bullet
								wep.FireWeaponBullet( myEye, shootDir, 1, dmgType )
							}

							shotsFired++
							burstRemaining--

							local clip = wep.GetWeaponPrimaryClipCount()
							if ( clip <= 1 )
								wep.SetWeaponPrimaryClipCount( isTitan ? 40 : 24 )

							local magLimit = isTitan ? 20 : 14
							if ( shotsFired >= magLimit )
							{
								shotsFired = 0
								burstRemaining = RandomInt( 3 ) + 3
								reloadUntil = now + RandomFloat( 1.6, 2.2 )
							}
							else if ( burstRemaining <= 0 )
							{
								burstRemaining = RandomInt( 3 ) + 3
								nextFireTime = now + RandomFloat( 0.45, 0.85 )
							}
							else
							{
								nextFireTime = now + ( isTitan ? 0.23 : 0.16 )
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
							nextFireTime = now + 0.40
						}
					}
				}
			}
		}
		else
		{
			lastTargetEnt = null

			if ( macroObjectivePos == null || now >= nextMacroPickTime || Distance( myOrigin, macroObjectivePos ) < 320.0 )
			{
				macroObjectivePos = OfflineBots_PickMacroObjective( bot, myOrigin )
				nextMacroPickTime = now + RandomFloat( 8.0, 12.0 )
			}

			local macroGoal = titanGoalPos
			if ( macroGoal == null && isRetreating )
				macroGoal = myOrigin + retreatDir * 450.0
			if ( macroGoal == null && lastKnownEnemyPos != null && now < chaseUntil )
				macroGoal = lastKnownEnemyPos
			if ( macroGoal == null )
				macroGoal = macroObjectivePos

			if ( waypointPos == null || now >= waypointExpireTime || Distance( myOrigin, waypointPos ) < 95.0 )
			{
				if ( prioritizeTitanEmbark && Distance( myOrigin, titanGoalPos ) < 600.0
					&& TraceLineSimple( myOrigin + Vector( 0, 0, 28 ), titanGoalPos + Vector( 0, 0, 28 ), bot ) >= 0.90
					&& TraceLineSimple( myEye, titanGoalPos + Vector( 0, 0, 72 ), bot ) >= 0.85 )
				{
					waypointPos = titanGoalPos
					waypointExpireTime = now + 2.0
				}
				else
				{
					local nextWp = OfflineBots_PickNextWaypoint( bot, myOrigin, myEye, desiredDir, recentNodes, macroGoal )
					if ( nextWp != null )
					{
						recentNodes.append( nextWp.nearest )
						if ( recentNodes.len() > 14 )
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
			}

			local toWp = waypointPos - myOrigin
			local flatWp = OfflineBots_Normalize2D( toWp )

			if ( now < wallrunApproachUntil && !isTitan )
				flatWp = wallrunApproachDir
			else if ( now < avoidUntil && avoidSteerDeg != 0.0 )
				flatWp = OfflineBots_Rotate2D( flatWp, avoidSteerDeg )

			desiredDir = flatWp
			desiredSpeed = isTitan ? OB_TITAN_RUN_SPEED : pilotBaseRun

			// Jump to climb high waypoint / Evac Ship
			if ( !isTitan && onGround && toWp.z > 55.0 && Distance( myOrigin, waypointPos ) < 260.0 && now - lastJumpTime > 0.7 )
			{
				wantJump = true
				pendingDoubleJumpTime = now + 0.25
			}

			local wpAng = flatWp.GetAngles()
			targetYaw = wpAng.y
			targetPitch = 0.0
		}

		// -----------------------------------------------------------------
		// G. Native Wallrun Triggering + 3-Tier Parkour & Obstacle Avoidance
		// -----------------------------------------------------------------
		if ( !isTitan && nativeWallrunning )
		{
			if ( nativeWallrunStartTime <= 0.0 )
				nativeWallrunStartTime = now

			// Perform authentic Wall-Jump after 0.75-1.35s on wall or if obstacle ahead
			if ( now - nativeWallrunStartTime >= 0.85 )
			{
				wantJump = true
				nativeWallrunStartTime = 0.0
				nextWallrunTime = now + RandomFloat( 1.6, 3.0 )
			}
		}
		else
		{
			nativeWallrunStartTime = 0.0
		}

		if ( now >= nextObstacleTime )
		{
			nextObstacleTime = now + OB_OBSTACLE_INTERVAL

			local probeDist = isTitan ? 105.0 : 76.0
			local midStart = myOrigin + Vector( 0.0, 0.0, 56.0 )

			// 1. Trigger authentic native Wallrun when running alongside a clear wall!
			if ( useNativeMove && !isTitan && !engageInCombat && !nativeWallrunning && !nativeMantling && onGround && now >= nextWallrunTime )
			{
				local fwdClear = TraceLineSimple( midStart, midStart + desiredDir * 145.0, bot )
				if ( fwdClear >= 0.85 )
				{
					local leftVec = Vector( -desiredDir.y, desiredDir.x, 0.0 )
					local rightVec = Vector( desiredDir.y, -desiredDir.x, 0.0 )
					local leftWall = TraceLineSimple( midStart, midStart + leftVec * 68.0, bot )
					local rightWall = TraceLineSimple( midStart, midStart + rightVec * 68.0, bot )

					if ( leftWall < 0.90 || rightWall < 0.90 )
					{
						// Angle ~22 deg into the wall and jump -> CGameMovement engages real Wallrun!
						local intoDeg = ( leftWall <= rightWall ) ? 22.0 : -22.0
						wallrunApproachDir = OfflineBots_Rotate2D( desiredDir, intoDeg )
						wallrunApproachUntil = now + 0.55
						nextWallrunTime = now + RandomFloat( 2.2, 4.2 )
						wantJump = true
					}
				}
			}

			// 2. Forward obstacle / rooftop / wall avoidance
			if ( !nativeWallrunning && !nativeMantling )
			{
				local lowStart = myOrigin + Vector( 0.0, 0.0, 28.0 )
				local lowFrac = TraceLineSimple( lowStart, lowStart + desiredDir * probeDist, bot )

				if ( lowFrac < 0.95 )
				{
					local midFrac = TraceLineSimple( midStart, midStart + desiredDir * ( probeDist + 16.0 ), bot )

					if ( !isTitan && midFrac >= 0.90 && onGround && now - lastJumpTime > 0.45 )
					{
						wantJump = true
						wallHitStreak = 0
					}
					else if ( !isTitan && midFrac < 0.90 )
					{
						local highStart = myOrigin + Vector( 0.0, 0.0, 140.0 )
						local highFrac = TraceLineSimple( highStart, highStart + desiredDir * ( probeDist + 24.0 ), bot )

						if ( highFrac >= 0.90 && onGround && now - lastJumpTime > 0.75 )
						{
							wantJump = true
							pendingDoubleJumpTime = now + 0.25
							wallHitStreak = 0
						}
						else
						{
							wallHitStreak++
							local leftDir = OfflineBots_Rotate2D( desiredDir, 52.0 )
							local rightDir = OfflineBots_Rotate2D( desiredDir, -52.0 )
							local leftFrac = TraceLineSimple( midStart, midStart + leftDir * 125.0, bot )
							local rightFrac = TraceLineSimple( midStart, midStart + rightDir * 125.0, bot )

							if ( leftFrac > rightFrac + 0.1 )
								avoidSteerDeg = 58.0
							else if ( rightFrac > leftFrac + 0.1 )
								avoidSteerDeg = -58.0
							else
								avoidSteerDeg = ( RandomInt( 2 ) == 0 ) ? 85.0 : -85.0

							avoidUntil = now + 0.65
							if ( wallHitStreak >= 2 || ( leftFrac < 0.5 && rightFrac < 0.5 ) )
							{
								waypointPos = null
								wallHitStreak = 0
							}
						}
					}
					else if ( isTitan )
					{
						local leftDir = OfflineBots_Rotate2D( desiredDir, 48.0 )
						local rightDir = OfflineBots_Rotate2D( desiredDir, -48.0 )
						local leftFrac = TraceLineSimple( midStart, midStart + leftDir * 150.0, bot )
						local rightFrac = TraceLineSimple( midStart, midStart + rightDir * 150.0, bot )
						avoidSteerDeg = ( leftFrac >= rightFrac ) ? 58.0 : -58.0
						avoidUntil = now + 0.70
						if ( leftFrac < 0.45 && rightFrac < 0.45 )
							waypointPos = null
					}
				}
				else
				{
					wallHitStreak = 0
				}
			}
		}

		// -----------------------------------------------------------------
		// H. Every-Frame Smooth Aim + Native Movement Inputs (or 60Hz Fallback)
		// -----------------------------------------------------------------
		local maxTurn = turnRateDegPerSec * dt
		curYaw = OfflineBots_ApproachAngle( curYaw, targetYaw, maxTurn )
		curPitch = OfflineBots_ApproachAngle( curPitch, targetPitch, maxTurn * 0.75 )
		bot.SnapEyeAngles( Vector( curPitch, curYaw, 0.0 ) )

		local sep = OfflineBots_ComputeSeparation( bot, myOrigin, isTitan )
		local finalDir = OfflineBots_Normalize2D( Vector( desiredDir.x + sep.x * 1.15, desiredDir.y + sep.y * 1.15, 0.0 ) )

		// Handle scheduled double-jump pulse
		local fireJumpPulse = wantJump
		if ( !isTitan && pendingDoubleJumpTime > 0.0 && now >= pendingDoubleJumpTime )
		{
			pendingDoubleJumpTime = 0.0
			if ( !onGround )
				fireJumpPulse = true
		}

		if ( useNativeMove )
		{
			// Project world desired direction into local view-relative forward/side speeds!
			// Source Engine: yaw=0 -> fwd=(1,0), yaw=90 -> fwd=(0,1), right=(sin(yaw), -cos(yaw))
			local yRad = curYaw * 0.0174532925
			local cy = cos( yRad )
			local sy = sin( yRad )
			local fwdInput = OfflineBots_Clamp( finalDir.x * cy + finalDir.y * sy, -1.0, 1.0 )
			local sideInput = OfflineBots_Clamp( finalDir.x * sy - finalDir.y * cy, -1.0, 1.0 )

			// While actively wallrunning, hold clean forward momentum so CGameMovement sustains the wallrun!
			if ( nativeWallrunning )
			{
				fwdInput = 1.0
				sideInput = 0.0
				wantSprint = true
			}

			local btns = 0
			if ( fwdInput > 0.25 )
				btns = btns | MOVE_BUTTON_FORWARD
			else if ( fwdInput < -0.25 )
				btns = btns | MOVE_BUTTON_BACK

			if ( sideInput > 0.25 )
				btns = btns | MOVE_BUTTON_MOVERIGHT
			else if ( sideInput < -0.25 )
				btns = btns | MOVE_BUTTON_MOVELEFT

			local cmd = bot.s.ob_cmd
			cmd.active = true
			cmd.fwd = fwdInput
			cmd.side = sideInput
			cmd.buttons = btns
			cmd.sprint = wantSprint

			if ( fireJumpPulse || ( wantTitanDash && isTitan ) )
			{
				cmd.wantJump = true
				lastJumpTime = now
			}
		}
		else
		{
			// Automatic 60Hz SetVelocity fallback if Movement API v3 is unavailable
			local curVel = bot.GetVelocity()
			local targetVx = finalDir.x * desiredSpeed
			local targetVy = finalDir.y * desiredSpeed
			local accelRate = onGround ? OB_GROUND_ACCEL : OB_AIR_ACCEL
			local blend = OfflineBots_Clamp( accelRate * dt, 0.0, 1.0 )
			local newVx = curVel.x + ( targetVx - curVel.x ) * blend
			local newVy = curVel.y + ( targetVy - curVel.y ) * blend
			local newVz = curVel.z

			if ( wantTitanDash && isTitan && onGround )
			{
				newVx = finalDir.x * 640.0
				newVy = finalDir.y * 640.0
				try { EmitSoundOnEntity( bot, "Stryder_Dash_3P" ) } catch ( eDash ) {}
			}
			else if ( fireJumpPulse && !isTitan )
			{
				newVz = onGround ? OB_PILOT_JUMP_Z : OB_PILOT_DOUBLE_JUMP_Z
				lastJumpTime = now
			}

			bot.SetVelocity( Vector( newVx, newVy, newVz ) )
		}

		WaitFrame()
	}
}

//-----------------------------------------------------------------------------
// Private Match Lobby Presence: shows Corpsenia_AI_01..11 in the 6v6 roster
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
			try { ServerCommand( "kickid " + p.GetUserId() ) } catch ( e ) {}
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

	if ( allyBots.len() > OB_ALLY_COUNT && enemyBots.len() < OB_ENEMY_COUNT )
	{
		local moveBot = allyBots[ allyBots.len() - 1 ]
		try { moveBot.SetTeam( enemyTeam ) } catch ( e ) {}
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

						printl( "[OfflinePilotBots] Populating Private Match lobby with Corpsenia_AI_01..11." )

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
	OfflineBots_RegisterMoveProgram()
	thread OfflineBots_SupervisorThread()
	thread OfflineBots_AutoSpawnThread()
}

OfflineBots_Main()
