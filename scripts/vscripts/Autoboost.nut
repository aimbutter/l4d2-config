// ============================================================================
//  L4D2 Auto-Boost — Auto & Jumper Key-Trigger Autoshoot (GL/Bile/Molo/Pipe)
//
//  Auto Formula:
//    trigger_dist = target_dist + max(velToward, 0) * spawn_delay
//
//  Chat Commands:
//    !gl   <bot> <pitch> [0/1|stand/duck] [auto|close|far] [key]
//    !bile <bot> <pitch> [0/1|stand/duck] [auto|close|far] [key]
//    !molo <bot> <pitch> [0/1|stand/duck] [auto|close|far] [key]
//    !pipe <bot> <pitch> [0/1|stand/duck] [auto|close|far] [key]
//    !manual                              (Toggle KEY trigger vs AUTO trigger)
//    !mode [auto|key]                     (Show or set trigger mode)
//    !key [e|space|m2|r|shift|ctrl|m1|m3] (Show or set jumper trigger button)
//    !lock                                (Re-lock yaw toward where you stand)
//    !air                                 (Toggle AIR ONLY vs AIR+GND in auto)
//    !cheat / !boostcheat                 (Toggle auto-give & GL refill — ON)
//    !rearm                               (Toggle auto-rearm — ON)
//    !dist [u] / !cdist [u] / !fdist [u]  (Set auto / close / far spawn dist)
//    !sdelay [gl|bile|molo|pipe] [sec]    (Set measured spawn delay)
//    !delay [ticks]                       (Extra manual trigger delay in ticks)
//    !cfg                                 (Show current config)
//    !cancel                              (Stop & release bot)
//
//  Optional custom key bind (console):
//    bind f "script AB_ManualFire()"
// ============================================================================

const IN_ATTACK  = 1;
const IN_JUMP    = 2;
const IN_DUCK    = 4;
const IN_USE     = 32;
const IN_ATTACK2 = 2048;
const IN_RELOAD  = 8192;
const IN_SPEED   = 131072;
const IN_ZOOM    = 524288;

const RAD2DEG    = 57.2957795;
const DEG2RAD    = 0.0174532925;

::AutoBoostConfig <- {
    // Modes
    cheat_mode     = true,    // Auto-give missing GL/throwables & refill GL clip
    trigger_mode   = "auto",  // "auto" (distance) or "key" (jumper button press)
    trigger_button = IN_USE,  // Default key for "key" mode: E (IN_USE)
    require_air    = true,    // Auto mode only: true = fire only while airborne
    ignore_bots    = true,    // Only human jumpers trigger
    auto_rearm     = true,    // Re-arm after each rep with same yaw/pitch/mode
    rearm_delay    = 0.80,    // Wait after rep before re-arming
    rearm_max_wait = 2.50,    // Auto mode fallback wait if jumper stays airborne
    attack_chat    = true,    // Print "[AutoBoost] <Name> IN_ATTACK" in chat

    // Target XY distance in front of booster WHEN THE PROJECTILE SPAWNS (auto mode)
    dist           = 32.0,    // "auto" distance (!dist)
    close_dist     = 20.0,    // "close" distance — walk + close jump (!cdist)
    far_dist       = 42.0,    // "far" distance — run + far jump (!fdist)
    min_dist       = -15.0,   // Allow super-close / overhead boosts
    max_side       = 50.0,    // Left/right tolerance off the locked aim line

    // Fixed spawn delay per weapon (seconds from IN_ATTACK to projectile spawn)
    // Match to console "spawned +X.XXXs" via !sdelay
    spawn_delay = {
        weapon_grenade_launcher = 0.033,
        weapon_vomitjar         = 0.250,
        weapon_molotov          = 0.250,
        weapon_pipe_bomb        = 0.250
    },

    // Timing
    delay_ticks    = 0,       // Extra post-trigger delay in measured server ticks
    switch_delay   = 0.30,    // Wait after weapon switch before priming throwable
    prep_gl        = 0.30,    // Wait after GL equip before allowing trigger
    prep_throwable = 0.60,    // Pin-pull hold time before throwable can release
    detect_window  = 0.75,    // Console tracking window after trigger
    poll_rate      = 0.001
};

if (!("g_aAutoBoostUsers" in getroottable()))
    ::g_aAutoBoostUsers <- [];

if (!("g_aAutoBoostRearm" in getroottable()))
    ::g_aAutoBoostRearm <- [];

if (!("g_flAutoBoostTickDt" in getroottable()))
    ::g_flAutoBoostTickDt <- 0.033333;

if (!("g_flAutoBoostLastTime" in getroottable()))
    ::g_flAutoBoostLastTime <- -1.0;

// ============================================================================
//  Helpers
// ============================================================================

function AB_Abs(v) { return (v < 0.0) ? -v : v; }

function AB_Clamp(v, lo, hi)
{
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

function AB_Trim(s)
{
    if (s == null) return "";
    local start = 0;
    local end = s.len() - 1;
    while (start <= end && (s[start] == ' ' || s[start] == '\t' || s[start] == '\r' || s[start] == '\n'))
        start++;
    while (end >= start && (s[end] == ' ' || s[end] == '\t' || s[end] == '\r' || s[end] == '\n'))
        end--;
    if (start > end) return "";
    return s.slice(start, end + 1);
}

function AB_SplitArgs(str)
{
    local out = [];
    local cleaned = AB_Trim(str);
    if (cleaned.len() == 0) return out;
    foreach (part in split(cleaned, " "))
    {
        if (part.len() > 0)
            out.append(part);
    }
    return out;
}

function AB_ParseFloat(str)
{
    local s = AB_Trim(str);
    if (s == "") return null;
    local hasDigit = false;
    for (local i = 0; i < s.len(); i++)
    {
        local c = s[i];
        if (c >= '0' && c <= '9') hasDigit = true;
        else if (c != '+' && c != '-' && c != '.') return null;
    }
    if (!hasDigit) return null;
    try { return s.tofloat(); }
    catch (e) { return null; }
}

function AB_ParseInt(str)
{
    local s = AB_Trim(str);
    if (s == "") return null;
    local hasDigit = false;
    for (local i = 0; i < s.len(); i++)
    {
        local c = s[i];
        if (c >= '0' && c <= '9') hasDigit = true;
        else if (c != '+' && c != '-') return null;
    }
    if (!hasDigit) return null;
    try { return s.tointeger(); }
    catch (e) { return null; }
}

function AB_ParseButton(name)
{
    switch (name.tolower())
    {
        case "e":
        case "use":     return IN_USE;
        case "space":
        case "jump":    return IN_JUMP;
        case "m2":
        case "shove":
        case "attack2": return IN_ATTACK2;
        case "r":
        case "reload":  return IN_RELOAD;
        case "shift":
        case "walk":
        case "speed":   return IN_SPEED;
        case "ctrl":
        case "duck":
        case "crouch":  return IN_DUCK;
        case "m1":
        case "attack":  return IN_ATTACK;
        case "m3":
        case "zoom":    return IN_ZOOM;
    }
    return null;
}

function AB_GetButtonName(btn)
{
    switch (btn)
    {
        case IN_USE:     return "E";
        case IN_JUMP:    return "SPACE";
        case IN_ATTACK2: return "M2";
        case IN_RELOAD:  return "R";
        case IN_SPEED:   return "SHIFT";
        case IN_DUCK:    return "CTRL";
        case IN_ATTACK:  return "M1";
        case IN_ZOOM:    return "M3";
    }
    return btn.tostring();
}

function AB_ChatAll(msg)
{
    local p = null;
    while ((p = Entities.FindByClassname(p, "player")) != null)
    {
        if (p.IsValid() && !IsPlayerABot(p))
            ClientPrint(p, 3, msg);
    }
}

function AutoBoost_UpdateTickInterval(now)
{
    if (::g_flAutoBoostLastTime >= 0.0)
    {
        local dt = now - ::g_flAutoBoostLastTime;
        if (dt >= 0.004 && dt <= 0.05)
            ::g_flAutoBoostTickDt = dt;
    }
    ::g_flAutoBoostLastTime = now;
    return ::g_flAutoBoostTickDt;
}

function GetSurvivorCharName(ent)
{
    if (ent == null || !ent.IsValid())
        return "";

    switch (NetProps.GetPropInt(ent, "m_survivorCharacter"))
    {
        case 0: return "nick";
        case 1: return "rochelle";
        case 2: return "coach";
        case 3: return "ellis";
        case 4: return "bill";
        case 5: return "zoey";
        case 6: return "francis";
        case 7: return "louis";
    }

    local mdl = ent.GetModelName().tolower();
    if (mdl.find("gambler") != null)   return "nick";
    if (mdl.find("producer") != null)  return "rochelle";
    if (mdl.find("coach") != null)     return "coach";
    if (mdl.find("mechanic") != null)  return "ellis";
    if (mdl.find("namvet") != null)    return "bill";
    if (mdl.find("teenangst") != null) return "zoey";
    if (mdl.find("biker") != null)     return "francis";
    if (mdl.find("manager") != null)   return "louis";
    return "";
}

function GetDisplayCharName(ent)
{
    if (ent == null || !ent.IsValid())
        return "Unknown";
    local lower = GetSurvivorCharName(ent);
    if (lower.len() > 0)
        return lower.slice(0, 1).toupper() + lower.slice(1);
    return ent.GetPlayerName();
}

function ResolveLocalHost(exclude = null)
{
    local p = null;
    while ((p = Entities.FindByClassname(p, "player")) != null)
    {
        if (p.IsValid() && p != exclude && !IsPlayerABot(p) && NetProps.GetPropInt(p, "m_iTeamNum") == 2)
            return p;
    }
    return null;
}

function FindSurvivorByName(query)
{
    local q = query.tolower();
    local p = null;
    while ((p = Entities.FindByClassname(p, "player")) != null)
    {
        if (!p.IsValid() || NetProps.GetPropInt(p, "m_iTeamNum") != 2)
            continue;
        if (GetSurvivorCharName(p) == q || p.GetPlayerName().tolower().find(q) != null)
            return p;
    }
    return null;
}

function FindWeaponEnt(hPlayer, weaponClass)
{
    local inv = {};
    GetInvTable(hPlayer, inv);
    foreach (slot, item in inv)
    {
        if (item != null && item.IsValid() && item.GetClassname() == weaponClass)
            return item;
    }
    return null;
}

function GetGiveItemName(weaponClass)
{
    switch (weaponClass)
    {
        case "weapon_grenade_launcher": return "grenade_launcher";
        case "weapon_vomitjar":         return "vomitjar";
        case "weapon_molotov":          return "molotov";
        case "weapon_pipe_bomb":        return "pipe_bomb";
    }
    return "";
}

function GetWeaponClassFromShort(shortName)
{
    switch (shortName.tolower())
    {
        case "gl":   return "weapon_grenade_launcher";
        case "bile": return "weapon_vomitjar";
        case "molo": return "weapon_molotov";
        case "pipe": return "weapon_pipe_bomb";
    }
    return "";
}

function GetWeaponLabel(weaponClass)
{
    switch (weaponClass)
    {
        case "weapon_grenade_launcher": return "GL";
        case "weapon_vomitjar":         return "Bile";
        case "weapon_molotov":          return "Molo";
        case "weapon_pipe_bomb":        return "Pipe";
    }
    return weaponClass;
}

function GetProjectileClass(weaponClass)
{
    switch (weaponClass)
    {
        case "weapon_grenade_launcher": return "grenade_launcher_projectile";
        case "weapon_vomitjar":         return "vomitjar_projectile";
        case "weapon_molotov":          return "molotov_projectile";
        case "weapon_pipe_bomb":        return "pipe_bomb_projectile";
    }
    return "";
}

function GetPlayerTrueVelocity(ent)
{
    if (ent == null || !ent.IsValid())
        return Vector(0, 0, 0);

    local vx = NetProps.GetPropFloatArray(ent, "m_vecVelocity", 0);
    local vy = NetProps.GetPropFloatArray(ent, "m_vecVelocity", 1);
    local vz = NetProps.GetPropFloatArray(ent, "m_vecVelocity", 2);
    local vb = NetProps.GetPropVector(ent, "m_vecBaseVelocity");
    return Vector(vx + vb.x, vy + vb.y, vz + vb.z);
}

function AB_GetSpawnDelay(weaponClass)
{
    if (weaponClass in ::AutoBoostConfig.spawn_delay)
        return ::AutoBoostConfig.spawn_delay[weaponClass];
    return 0.250;
}

function AB_RefillGLIfNeeded(wEnt, now)
{
    if (!::AutoBoostConfig.cheat_mode || wEnt == null || !wEnt.IsValid())
        return;

    if (NetProps.GetPropInt(wEnt, "m_iClip1") <= 0)
    {
        NetProps.SetPropInt(wEnt, "m_iClip1", 1);
        if (NetProps.HasProp(wEnt, "m_bInReload"))
            NetProps.SetPropInt(wEnt, "m_bInReload", 0);
        if (NetProps.HasProp(wEnt, "m_flNextPrimaryAttack"))
            NetProps.SetPropFloat(wEnt, "m_flNextPrimaryAttack", now);
    }
}

function AB_ComputeLockedYaw(hBooster, hJumperRef)
{
    if (hJumperRef != null && hJumperRef.IsValid() && hJumperRef != hBooster)
    {
        local dx = hJumperRef.GetOrigin().x - hBooster.GetOrigin().x;
        local dy = hJumperRef.GetOrigin().y - hBooster.GetOrigin().y;
        if (dx * dx + dy * dy >= 1.0)
            return atan2(dy, dx) * RAD2DEG;
    }
    return hBooster.EyeAngles().y;
}

function AB_GetTargetDist(jumpMode)
{
    if (jumpMode == "close") return ::AutoBoostConfig.close_dist;
    if (jumpMode == "far")   return ::AutoBoostConfig.far_dist;
    return ::AutoBoostConfig.dist;
}

function AB_BuildHitInfo(hBooster, tParams, hJumper, srcLabel, trigDist = 0.0)
{
    local bPos      = hBooster.GetOrigin();
    local sPos      = hJumper.GetOrigin();
    local dx        = sPos.x - bPos.x;
    local dy        = sPos.y - bPos.y;
    local fwdX      = tParams.fwd_x;
    local fwdY      = tParams.fwd_y;
    local sVel      = GetPlayerTrueVelocity(hJumper);

    return {
        jumper    = hJumper,
        distAlong = dx * fwdX + dy * fwdY,
        sideOff   = -dx * fwdY + dy * fwdX,
        velToward = -(sVel.x * fwdX + sVel.y * fwdY),
        trigDist  = trigDist,
        src       = srcLabel
    };
}

// Instant manual fire helper — bind in console: bind f "script AB_ManualFire()"
function AB_ManualFire()
{
    local count = 0;
    foreach (hB in ::g_aAutoBoostUsers)
    {
        if (hB == null || !hB.IsValid()) continue;
        hB.ValidateScriptScope();
        local sc = hB.GetScriptScope();
        if ("autoboost" in sc && sc.autoboost != null && !sc.autoboost.input_sent)
        {
            sc.autoboost.manual_fire = true;
            count++;
        }
    }
    if (count == 0)
        printl("[AutoBoost] AB_ManualFire: no armed booster ready.");
}

function AutoBoost_ApplyTriggerMode(newMode)
{
    ::AutoBoostConfig.trigger_mode = newMode;

    foreach (hB in ::g_aAutoBoostUsers)
    {
        if (hB == null || !hB.IsValid()) continue;
        hB.ValidateScriptScope();
        local sc = hB.GetScriptScope();
        if ("autoboost" in sc && sc.autoboost != null && !sc.autoboost.input_sent)
        {
            sc.autoboost.trig_mode        = newMode;
            sc.autoboost.triggered_jumper = null;
            sc.autoboost.manual_fire      = false;
            sc.autoboost.prev_btn_map.clear();
        }
    }

    foreach (e in ::g_aAutoBoostRearm)
    {
        if (e != null)
            e.trigMode = newMode;
    }
}

// ============================================================================
//  Setup, Cleanup & Rearm
// ============================================================================

function AutoBoost_IsValid(hPlayer)
{
    if (hPlayer == null || !hPlayer.IsValid())
        return false;
    if (NetProps.GetPropInt(hPlayer, "m_iTeamNum") != 2)
        return false;
    if (NetProps.GetPropInt(hPlayer, "m_lifeState") != 0)
        return false;
    if (NetProps.GetPropInt(hPlayer, "m_isIncapacitated") != 0)
        return false;

    hPlayer.ValidateScriptScope();
    local scope = hPlayer.GetScriptScope();
    if ("autoboost" in scope && scope.autoboost != null)
        return false;

    return true;
}

function AutoBoost_CleanupUser(hPlayer, keepDuck = false, releaseBot = true)
{
    if (hPlayer != null && hPlayer.IsValid())
    {
        local curForced = NetProps.GetPropInt(hPlayer, "m_afButtonForced");
        local newForced = keepDuck ? (curForced & ~IN_ATTACK) : (curForced & ~(IN_ATTACK | IN_DUCK));
        NetProps.SetPropInt(hPlayer, "m_afButtonForced", newForced);

        if (releaseBot && IsPlayerABot(hPlayer))
            CommandABot({ cmd = 3, bot = hPlayer });

        hPlayer.ValidateScriptScope();
        local scope = hPlayer.GetScriptScope();
        if ("autoboost" in scope)
            delete scope.autoboost;
    }

    for (local i = ::g_aAutoBoostUsers.len() - 1; i >= 0; i--)
    {
        if (::g_aAutoBoostUsers[i] == hPlayer || ::g_aAutoBoostUsers[i] == null || !::g_aAutoBoostUsers[i].IsValid())
            ::g_aAutoBoostUsers.remove(i);
    }
}

function AutoBoost_RemoveRearm(hBooster)
{
    for (local i = ::g_aAutoBoostRearm.len() - 1; i >= 0; i--)
    {
        local e = ::g_aAutoBoostRearm[i];
        if (e == null || e.booster == hBooster || e.booster == null || !e.booster.IsValid())
            ::g_aAutoBoostRearm.remove(i);
    }
}

function AutoBoost_QueueRearm(hBooster, tParams, now)
{
    if (!::AutoBoostConfig.auto_rearm || hBooster == null || !hBooster.IsValid())
        return;

    AutoBoost_RemoveRearm(hBooster);
    ::g_aAutoBoostRearm.append({
        booster     = hBooster,
        jumperRef   = tParams.jumper_ref,
        weapon      = tParams.weapon,
        isThrowable = tParams.isThrowable,
        pitch       = tParams.fixedPitch,
        lockedYaw   = tParams.locked_yaw,
        duck        = (tParams.duck != 0),
        jumpMode    = tParams.jump_mode,
        trigMode    = tParams.trig_mode,
        readyAt     = now + ::AutoBoostConfig.rearm_delay,
        forceAt     = now + ::AutoBoostConfig.rearm_max_wait
    });
}

function ForceBoosterState(hBooster, tParams, buttonMask, now, needSwitch)
{
    if (needSwitch && (tParams.last_switch_cmd < 0.0 || now - tParams.last_switch_cmd >= 0.15))
    {
        hBooster.SwitchToItem(tParams.weapon);
        tParams.last_switch_cmd = now;
    }

    hBooster.SnapEyeAngles(tParams.angles);
    NetProps.SetPropInt(hBooster, "m_afButtonForced", buttonMask);
}

function AutoBoost_Setup(hBooster, hJumperRef, weaponClass, isThrowable, flPitch, bDuck = false, jumpMode = "auto", overrideYaw = null, overrideTrigMode = null)
{
    if (!AutoBoost_IsValid(hBooster))
        return null;

    local now  = Time();
    local wEnt = FindWeaponEnt(hBooster, weaponClass);
    if (wEnt == null)
    {
        if (!::AutoBoostConfig.cheat_mode)
            return null;

        local giveName = GetGiveItemName(weaponClass);
        if (giveName == "")
            return null;

        hBooster.GiveItem(giveName);
    }
    else if (!isThrowable)
    {
        AB_RefillGLIfNeeded(wEnt, now);
    }

    local clampedPitch = AB_Clamp(flPitch, -89.0, 89.0);
    local lockedYaw    = (overrideYaw != null) ? overrideYaw : AB_ComputeLockedYaw(hBooster, hJumperRef);
    local lockedAng    = QAngle(clampedPitch, lockedYaw, 0.0);
    local yawRad       = lockedYaw * DEG2RAD;
    local finalTrig    = (overrideTrigMode != null) ? overrideTrigMode : ::AutoBoostConfig.trigger_mode;

    hBooster.ValidateScriptScope();
    local scope = hBooster.GetScriptScope();

    scope.autoboost <- {
        weapon           = weaponClass,
        projClass        = GetProjectileClass(weaponClass), // Kept for proj_traj.nut
        isThrowable      = isThrowable,
        fixedPitch       = clampedPitch,
        locked_yaw       = lockedYaw,
        fwd_x            = cos(yawRad),
        fwd_y            = sin(yawRad),
        angles           = lockedAng,                       // Kept for proj_traj.nut
        jumper_ref       = hJumperRef,
        duck             = bDuck ? IN_DUCK : 0,
        jump_mode        = jumpMode,
        trig_mode        = finalTrig,
        prev_btn_map     = {},
        manual_fire      = false,
        last_switch_cmd  = -1.0,
        equipped_at      = -1.0,
        primed_at        = -1.0,
        triggered_jumper = null,
        trig_src         = "",
        input_at         = 0.0,
        input_sent       = false,
        input_time       = 0.0,
        atk_clear_at     = 0.0,
        debug_time       = 0.0,
        old_projs        = {},
        proj_seen        = false,
        proj_ent         = null,
        track_jumper     = null,
        trig_along       = 0.0,
        trig_side        = 0.0,
        trig_vel         = 0.0,
        trig_thresh      = 0.0,
        spawn_along      = 0.0,
        spawn_dz         = 0.0,
        best_xy_dxy      = 999999.0,
        best_xy_dz       = 0.0,
        best_xy_along    = 0.0,
        best_xy_side     = 0.0,
        prev_dz          = null,
        prev_along       = 0.0,
        prev_side        = 0.0,
        best_z_crossed   = false,
        best_z_along     = 0.0,
        best_z_side      = 0.0,
        hit_proj         = false,
        hit_along        = 0.0,
        hit_side         = 0.0,
        hit_time         = 0.0
    };

    if (IsPlayerABot(hBooster))
        CommandABot({ cmd = 1, bot = hBooster, pos = hBooster.GetOrigin() });

    local activeWep = hBooster.GetActiveWeapon();
    local isHolding = (activeWep != null && activeWep.IsValid() && activeWep.GetClassname() == weaponClass);
    ForceBoosterState(hBooster, scope.autoboost, bDuck ? IN_DUCK : 0, now, !isHolding);

    ::g_aAutoBoostUsers.append(hBooster);
    AutoBoost_EnsureThinker();
    return lockedAng;
}

function AutoBoost_ProcessRearms(now)
{
    for (local i = ::g_aAutoBoostRearm.len() - 1; i >= 0; i--)
    {
        local e = ::g_aAutoBoostRearm[i];
        if (e == null || e.booster == null || !e.booster.IsValid() || NetProps.GetPropInt(e.booster, "m_lifeState") != 0)
        {
            if (e != null && e.booster != null && e.booster.IsValid() && IsPlayerABot(e.booster))
                CommandABot({ cmd = 3, bot = e.booster });
            ::g_aAutoBoostRearm.remove(i);
            continue;
        }

        local hB = e.booster;
        if (NetProps.GetPropInt(hB, "m_isIncapacitated") != 0)
        {
            if (IsPlayerABot(hB))
                CommandABot({ cmd = 3, bot = hB });
            ::g_aAutoBoostRearm.remove(i);
            continue;
        }

        // Keep bot aimed and planted while waiting to re-arm
        hB.SnapEyeAngles(QAngle(e.pitch, e.lockedYaw, 0.0));
        NetProps.SetPropInt(hB, "m_afButtonForced", e.duck ? IN_DUCK : 0);

        if (now < e.readyAt)
            continue;

        // In auto mode, wait until jumper resets; key mode only needs rearm_delay + fresh press
        if (e.trigMode == "auto" && now < e.forceAt && e.jumperRef != null && e.jumperRef.IsValid() && NetProps.GetPropInt(e.jumperRef, "m_lifeState") == 0)
        {
            if (::AutoBoostConfig.require_air)
            {
                if (NetProps.GetPropEntity(e.jumperRef, "m_hGroundEntity") == null)
                    continue;
            }
            else
            {
                local fwdX   = cos(e.lockedYaw * DEG2RAD);
                local fwdY   = sin(e.lockedYaw * DEG2RAD);
                local dx     = e.jumperRef.GetOrigin().x - hB.GetOrigin().x;
                local dy     = e.jumperRef.GetOrigin().y - hB.GetOrigin().y;
                local dAlong = dx * fwdX + dy * fwdY;
                if (dAlong < AB_GetTargetDist(e.jumpMode) + 50.0)
                    continue;
            }
        }

        local wEnt = FindWeaponEnt(hB, e.weapon);
        if (wEnt == null)
        {
            if (::AutoBoostConfig.cheat_mode)
            {
                local giveName = GetGiveItemName(e.weapon);
                if (giveName != "")
                {
                    hB.GiveItem(giveName);
                    e.readyAt = now + 0.15;
                    continue;
                }
            }
            AB_ChatAll(format("\x04[AutoBoost]\x01 %s out of %s - rearm stopped.",
                GetDisplayCharName(hB), GetWeaponLabel(e.weapon)));
            if (IsPlayerABot(hB))
                CommandABot({ cmd = 3, bot = hB });
            ::g_aAutoBoostRearm.remove(i);
            continue;
        }

        if (!e.isThrowable)
            AB_RefillGLIfNeeded(wEnt, now);

        ::g_aAutoBoostRearm.remove(i);
        AutoBoost_Setup(hB, e.jumperRef, e.weapon, e.isThrowable, e.pitch, e.duck, e.jumpMode, e.lockedYaw, e.trigMode);
    }
}

// ============================================================================
//  Trigger Search & Main Think Loop
// ============================================================================

function AB_FindButtonJumper(hBooster, tParams, aSurvivors)
{
    local btn = ::AutoBoostConfig.trigger_button;

    foreach (hSurv in aSurvivors)
    {
        if (hSurv == null || !hSurv.IsValid() || hSurv == hBooster)
            continue;
        if (::AutoBoostConfig.ignore_bots && IsPlayerABot(hSurv))
            continue;

        local idx        = hSurv.GetEntityIndex();
        local mask       = hSurv.GetButtonMask();
        local pressedNow = (mask & btn) != 0;

        // Default to pressedNow on first poll so holding a key across rearm won't fire
        local wasPressed = (idx in tParams.prev_btn_map) ? tParams.prev_btn_map[idx] : pressedNow;
        tParams.prev_btn_map[idx] <- pressedNow;

        if (pressedNow && !wasPressed)
            return AB_BuildHitInfo(hBooster, tParams, hSurv, "KEY:" + AB_GetButtonName(btn), 0.0);
    }
    return null;
}

function AB_FindTriggerJumper(hBooster, tParams, aSurvivors)
{
    local bPos       = hBooster.GetOrigin();
    local fwdX       = tParams.fwd_x;
    local fwdY       = tParams.fwd_y;
    local targetDist = AB_GetTargetDist(tParams.jump_mode);
    local spawnDelay = AB_GetSpawnDelay(tParams.weapon);
    local minD       = ::AutoBoostConfig.min_dist;
    local maxS       = ::AutoBoostConfig.max_side;
    local reqAir     = ::AutoBoostConfig.require_air;

    foreach (hSurv in aSurvivors)
    {
        if (hSurv == null || !hSurv.IsValid() || hSurv == hBooster)
            continue;
        if (::AutoBoostConfig.ignore_bots && IsPlayerABot(hSurv))
            continue;

        local isAir = (NetProps.GetPropEntity(hSurv, "m_hGroundEntity") == null);
        if (reqAir && !isAir)
            continue;

        local sPos      = hSurv.GetOrigin();
        local dx        = sPos.x - bPos.x;
        local dy        = sPos.y - bPos.y;
        local distAlong = dx * fwdX + dy * fwdY;
        local sideOff   = -dx * fwdY + dy * fwdX;

        if (AB_Abs(sideOff) > maxS || distAlong < minD)
            continue;

        local sVel      = GetPlayerTrueVelocity(hSurv);
        local velToward = -(sVel.x * fwdX + sVel.y * fwdY);

        // Grounded: ignore backing away. Airborne: allow straight-up/close jumps.
        if (!isAir && velToward < 10.0 && distAlong > 25.0)
            continue;
        if (isAir && velToward < -10.0 && distAlong > 25.0)
            continue;

        local vEff     = (velToward > 0.0) ? velToward : 0.0;
        local trigDist = targetDist + vEff * spawnDelay;

        if (distAlong <= trigDist)
            return AB_BuildHitInfo(hBooster, tParams, hSurv, "AUTO", trigDist);
    }
    return null;
}

function AutoBoost_Think()
{
    local now    = Time();
    local dtTick = AutoBoost_UpdateTickInterval(now);

    AutoBoost_ProcessRearms(now);

    if (::g_aAutoBoostUsers.len() == 0)
        return ::AutoBoostConfig.poll_rate;

    local aSurvivors = [];
    local p = null;
    while ((p = Entities.FindByClassname(p, "player")) != null)
    {
        if (p.IsValid() && NetProps.GetPropInt(p, "m_iTeamNum") == 2 && NetProps.GetPropInt(p, "m_lifeState") == 0)
            aSurvivors.append(p);
    }

    for (local i = ::g_aAutoBoostUsers.len() - 1; i >= 0; i--)
    {
        local hBooster = ::g_aAutoBoostUsers[i];
        if (hBooster == null || !hBooster.IsValid() || NetProps.GetPropInt(hBooster, "m_lifeState") != 0)
        {
            AutoBoost_CleanupUser(hBooster, false, true);
            continue;
        }

        hBooster.ValidateScriptScope();
        local scope = hBooster.GetScriptScope();
        if (!("autoboost" in scope) || scope.autoboost == null)
        {
            AutoBoost_CleanupUser(hBooster, false, true);
            continue;
        }

        local tParams = scope.autoboost;

        if (!tParams.input_sent)
        {
            local activeWep = hBooster.GetActiveWeapon();
            local isHolding = (activeWep != null && activeWep.IsValid() && activeWep.GetClassname() == tParams.weapon);

            if (!isHolding)
            {
                tParams.equipped_at      = -1.0;
                tParams.primed_at        = -1.0;
                tParams.triggered_jumper = null;
                tParams.manual_fire      = false;
                ForceBoosterState(hBooster, tParams, tParams.duck, now, true);
                continue;
            }

            if (tParams.equipped_at < 0.0)
                tParams.equipped_at = now;

            if (tParams.isThrowable)
            {
                if (now - tParams.equipped_at < ::AutoBoostConfig.switch_delay)
                {
                    tParams.manual_fire = false;
                    ForceBoosterState(hBooster, tParams, tParams.duck, now, false);
                    continue;
                }

                if (tParams.primed_at < 0.0)
                    tParams.primed_at = now;

                ForceBoosterState(hBooster, tParams, IN_ATTACK | tParams.duck, now, false);

                if (now - tParams.primed_at < ::AutoBoostConfig.prep_throwable)
                {
                    tParams.manual_fire = false;
                    continue;
                }
            }
            else
            {
                AB_RefillGLIfNeeded(activeWep, now);
                ForceBoosterState(hBooster, tParams, tParams.duck, now, false);

                if (now - tParams.equipped_at < ::AutoBoostConfig.prep_gl ||
                    NetProps.GetPropInt(activeWep, "m_iClip1") <= 0)
                {
                    tParams.manual_fire = false;
                    continue;
                }

                if (NetProps.HasProp(activeWep, "m_flNextPrimaryAttack") &&
                    NetProps.GetPropFloat(activeWep, "m_flNextPrimaryAttack") > now)
                {
                    tParams.manual_fire = false;
                    continue;
                }
            }

            if (tParams.triggered_jumper != null &&
                (!tParams.triggered_jumper.IsValid() || NetProps.GetPropInt(tParams.triggered_jumper, "m_lifeState") != 0))
            {
                tParams.triggered_jumper = null;
            }

            if (tParams.triggered_jumper == null)
            {
                local hit = null;

                if (tParams.manual_fire)
                {
                    tParams.manual_fire = false;
                    local hJ = (tParams.jumper_ref != null && tParams.jumper_ref.IsValid() && NetProps.GetPropInt(tParams.jumper_ref, "m_lifeState") == 0)
                        ? tParams.jumper_ref
                        : ResolveLocalHost(hBooster);
                    if (hJ != null)
                        hit = AB_BuildHitInfo(hBooster, tParams, hJ, "BIND", 0.0);
                }
                else if (tParams.trig_mode == "key")
                {
                    hit = AB_FindButtonJumper(hBooster, tParams, aSurvivors);
                }
                else
                {
                    hit = AB_FindTriggerJumper(hBooster, tParams, aSurvivors);
                }

                if (hit != null)
                {
                    tParams.triggered_jumper = hit.jumper;
                    tParams.trig_src         = hit.src;
                    tParams.trig_along       = hit.distAlong;
                    tParams.trig_side        = hit.sideOff;
                    tParams.trig_vel         = hit.velToward;
                    tParams.trig_thresh      = hit.trigDist;
                    tParams.input_at         = now + (::AutoBoostConfig.delay_ticks * dtTick) - 0.001;
                }
            }

            if (tParams.triggered_jumper != null && now >= tParams.input_at)
            {
                tParams.old_projs.clear();
                local hOld = null;
                while ((hOld = Entities.FindByClassname(hOld, tParams.projClass)) != null)
                {
                    if (hOld.IsValid() && NetProps.GetPropEntity(hOld, "m_hThrower") == hBooster)
                        tParams.old_projs[hOld.GetEntityIndex()] <- true;
                }

                tParams.track_jumper = tParams.triggered_jumper;
                hBooster.SnapEyeAngles(tParams.angles);

                if (tParams.isThrowable)
                {
                    NetProps.SetPropInt(hBooster, "m_afButtonForced", tParams.duck);
                    tParams.atk_clear_at = now + 0.35;
                }
                else
                {
                    NetProps.SetPropInt(hBooster, "m_afButtonForced", IN_ATTACK | tParams.duck);
                    local hold = (dtTick * 2.0 > 0.04) ? (dtTick * 2.0) : 0.04;
                    tParams.atk_clear_at = now + hold;
                }

                if (::AutoBoostConfig.attack_chat)
                {
                    AB_ChatAll(format("\x04[AutoBoost]\x01 %s IN_ATTACK (%s | %s | %s)",
                        GetDisplayCharName(hBooster),
                        GetWeaponLabel(tParams.weapon),
                        tParams.isThrowable ? "release" : "press",
                        tParams.trig_src));
                }

                printl(format("[AutoBoost] FIRE %s [%s | %s] | along=%.1fu side=%+.1fu vel=%.0f u/s trig=%.1fu | P=%+.1f Y=%+.1f",
                    GetWeaponLabel(tParams.weapon),
                    tParams.trig_src,
                    tParams.jump_mode.toupper(),
                    tParams.trig_along,
                    tParams.trig_side,
                    tParams.trig_vel,
                    tParams.trig_thresh,
                    tParams.angles.x,
                    tParams.angles.y));

                tParams.input_sent = true;
                tParams.input_time = now;
                tParams.debug_time = now + ::AutoBoostConfig.detect_window;
            }
        }
        else
        {
            hBooster.SnapEyeAngles(tParams.angles);

            if (tParams.atk_clear_at > 0.0 && now >= tParams.atk_clear_at)
            {
                local curForced = NetProps.GetPropInt(hBooster, "m_afButtonForced");
                NetProps.SetPropInt(hBooster, "m_afButtonForced", curForced & ~IN_ATTACK);
                tParams.atk_clear_at = 0.0;
            }

            if (!tParams.proj_seen)
            {
                local hProj = null;
                while ((hProj = Entities.FindByClassname(hProj, tParams.projClass)) != null)
                {
                    if (hProj.IsValid() &&
                        NetProps.GetPropEntity(hProj, "m_hThrower") == hBooster &&
                        !(hProj.GetEntityIndex() in tParams.old_projs))
                    {
                        tParams.proj_ent  = hProj;
                        tParams.proj_seen = true;

                        local dtSpawn = now - tParams.input_time;
                        local tTicks  = (dtSpawn / dtTick + 0.5).tointeger();
                        local hz      = (1.0 / dtTick + 0.5).tointeger();
                        local act     = tParams.isThrowable ? "release" : "press";

                        if (tParams.track_jumper != null && tParams.track_jumper.IsValid())
                        {
                            local jb = tParams.track_jumper.GetOrigin() - hBooster.GetOrigin();
                            local jp = hProj.GetOrigin() - tParams.track_jumper.GetOrigin();
                            tParams.spawn_along = jb.x * tParams.fwd_x + jb.y * tParams.fwd_y;
                            tParams.spawn_dz    = jp.z;
                        }

                        printl(format("[AutoBoost] %s spawned +%.3fs (%dt @ %dHz) after %s | jumperAlong=%.1fu projVsFeet=%+.1fu",
                            tParams.projClass, dtSpawn, tTicks, hz, act, tParams.spawn_along, tParams.spawn_dz));
                        break;
                    }
                }
            }

            if (tParams.proj_seen && tParams.proj_ent != null && tParams.proj_ent.IsValid() &&
                tParams.track_jumper != null && tParams.track_jumper.IsValid())
            {
                local jPos  = tParams.track_jumper.GetOrigin();
                local pPos  = tParams.proj_ent.GetOrigin();
                local r     = jPos - pPos;
                local dxy   = sqrt(r.x * r.x + r.y * r.y);
                local diffZ = pPos.z - jPos.z;
                local along = r.x * tParams.fwd_x + r.y * tParams.fwd_y;
                local side  = -r.x * tParams.fwd_y + r.y * tParams.fwd_x;

                if (NetProps.GetPropEntity(tParams.track_jumper, "m_hGroundEntity") == tParams.proj_ent)
                {
                    tParams.hit_proj  = true;
                    tParams.hit_along = along;
                    tParams.hit_side  = side;
                    tParams.hit_time  = now - tParams.input_time;
                }

                if (dxy < tParams.best_xy_dxy)
                {
                    tParams.best_xy_dxy   = dxy;
                    tParams.best_xy_dz    = diffZ;
                    tParams.best_xy_along = along;
                    tParams.best_xy_side  = side;
                }

                if (!tParams.best_z_crossed && tParams.prev_dz != null &&
                    ((tParams.prev_dz > 0.0 && diffZ <= 0.0) || (tParams.prev_dz < 0.0 && diffZ >= 0.0)))
                {
                    local frac = tParams.prev_dz / (tParams.prev_dz - diffZ);
                    tParams.best_z_along   = tParams.prev_along + (along - tParams.prev_along) * frac;
                    tParams.best_z_side    = tParams.prev_side  + (side  - tParams.prev_side)  * frac;
                    tParams.best_z_crossed = true;
                }

                tParams.prev_dz    = diffZ;
                tParams.prev_along = along;
                tParams.prev_side  = side;
            }

            local projGone = (tParams.proj_seen && (tParams.proj_ent == null || !tParams.proj_ent.IsValid()));
            if (tParams.hit_proj || (projGone && tParams.atk_clear_at == 0.0) || now >= tParams.debug_time)
            {
                if (!tParams.proj_seen)
                {
                    printl(format("[AutoBoost] RESULT: no %s spawned within %.2fs", tParams.projClass, ::AutoBoostConfig.detect_window));
                }
                else if (tParams.hit_proj)
                {
                    printl(format("[AutoBoost] RESULT HIT (+%.3fs) | along=%+.1fu side=%+.1fu",
                        tParams.hit_time, tParams.hit_along, tParams.hit_side));
                }
                else if (tParams.best_z_crossed)
                {
                    local tag = (tParams.best_z_along > 8.0) ? "EARLY"
                              : ((tParams.best_z_along < -8.0) ? "LATE" : "ALIGNED");
                    printl(format("[AutoBoost] RESULT MISS (%s at feetZ) | along=%+.1fu side=%+.1fu",
                        tag, tParams.best_z_along, tParams.best_z_side));
                }
                else
                {
                    local zLabel = (tParams.best_xy_dz >= 0.0) ? "ABOVE" : "BELOW";
                    printl(format("[AutoBoost] RESULT MISS | closestXY=%.1fu proj was %.1fu %s feet (along=%+.1fu side=%+.1fu)",
                        tParams.best_xy_dxy, AB_Abs(tParams.best_xy_dz), zLabel, tParams.best_xy_along, tParams.best_xy_side));
                }

                local keepDuck   = (tParams.duck != 0 && ::AutoBoostConfig.auto_rearm);
                local releaseBot = !::AutoBoostConfig.auto_rearm;
                AutoBoost_QueueRearm(hBooster, tParams, now);
                AutoBoost_CleanupUser(hBooster, keepDuck, releaseBot);
            }
        }
    }

    return ::AutoBoostConfig.poll_rate;
}

function AutoBoost_EnsureThinker()
{
    local world = Entities.First();
    if (world == null || !world.IsValid())
        return;

    world.ValidateScriptScope();
    local wScope = world.GetScriptScope();
    if (!("AutoBoostThinkHooked" in wScope))
    {
        wScope.AutoBoostThinkHooked <- true;
        wScope.AutoBoostThink <- function()
        {
            return AutoBoost_Think();
        }
        AddThinkToEnt(world, "AutoBoostThink");
    }
}

// ============================================================================
//  Chat Commands
// ============================================================================

function HandleBoostChatCommand(speaker, weaponClass, isThrowable, argsStr)
{
    local parts = AB_SplitArgs(argsStr);
    if (parts.len() < 2)
    {
        ClientPrint(speaker, 3, "\x04[AutoBoost]\x01 Usage: !gl/!bile/!molo/!pipe <bot> <pitch> [0/1|stand/duck] [auto|close|far] [key]");
        return;
    }

    local targetName = parts[0];
    local flPitch    = AB_ParseFloat(parts[1]);
    if (flPitch == null)
    {
        ClientPrint(speaker, 3, "\x04[AutoBoost]\x01 Invalid pitch number.");
        return;
    }

    local bDuck    = false;
    local jumpMode = "auto";
    local trigMode = null;

    for (local k = 2; k < parts.len(); k++)
    {
        local tok = parts[k].tolower();
        if (tok == "1" || tok == "duck")
            bDuck = true;
        else if (tok == "0" || tok == "stand")
            bDuck = false;
        else if (tok == "auto" || tok == "close" || tok == "far")
            jumpMode = tok;
        else if (tok == "key" || tok == "btn" || tok == "manual")
            trigMode = "key";
    }

    local hBooster = FindSurvivorByName(targetName);
    if (hBooster == null)
    {
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Survivor '%s' not found.", targetName));
        return;
    }

    local hJumperRef = (speaker != null && speaker.IsValid() && speaker != hBooster) ? speaker : ResolveLocalHost(hBooster);

    AutoBoost_RemoveRearm(hBooster);
    AutoBoost_CleanupUser(hBooster, false, false);

    local lockedAng = AutoBoost_Setup(hBooster, hJumperRef, weaponClass, isThrowable, flPitch, bDuck, jumpMode, null, trigMode);
    if (lockedAng == null)
    {
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 %s missing %s or incapacitated.", GetDisplayCharName(hBooster), weaponClass));
        return;
    }

    local activeTrig = (trigMode != null) ? trigMode : ::AutoBoostConfig.trigger_mode;
    local modeText   = (activeTrig == "key")
        ? ("KEY:" + AB_GetButtonName(::AutoBoostConfig.trigger_button))
        : ((::AutoBoostConfig.require_air ? "AIR/" : "GND/") + jumpMode.toupper());

    ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 %s READY (%s | P:%+.1f Y:%+.0f | %s | %s)",
        GetDisplayCharName(hBooster),
        GetWeaponLabel(weaponClass),
        lockedAng.x,
        lockedAng.y,
        bDuck ? "DUCK" : "STAND",
        modeText));
}

function OnAutoBoostSay(params)
{
    if (!("text" in params))
        return;

    local raw     = AB_Trim(params.text);
    local msg     = raw.tolower();
    local speaker = ("userid" in params && params.userid > 0) ? GetPlayerFromUserID(params.userid) : ResolveLocalHost();

    if (msg == "!cancel" || msg == "/cancel")
    {
        foreach (e in ::g_aAutoBoostRearm)
        {
            if (e != null && e.booster != null && e.booster.IsValid() && IsPlayerABot(e.booster))
                CommandABot({ cmd = 3, bot = e.booster });
        }
        ::g_aAutoBoostRearm.clear();
        for (local i = ::g_aAutoBoostUsers.len() - 1; i >= 0; i--)
            AutoBoost_CleanupUser(::g_aAutoBoostUsers[i], false, true);
        ClientPrint(speaker, 3, "\x04[AutoBoost]\x01 Cancelled");
        return;
    }

    if (msg == "!manual" || msg == "/manual")
    {
        local nextMode = (::AutoBoostConfig.trigger_mode == "key") ? "auto" : "key";
        AutoBoost_ApplyTriggerMode(nextMode);
        local extra = (nextMode == "key") ? (" (press " + AB_GetButtonName(::AutoBoostConfig.trigger_button) + ")") : "";
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Trigger mode: \x05%s\x01%s", nextMode.toupper(), extra));
        return;
    }

    if (msg == "!mode" || msg == "/mode")
    {
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Mode: \x05%s\x01 | Key: \x05%s\x01 (!mode auto|key, !key <btn>)",
            ::AutoBoostConfig.trigger_mode.toupper(), AB_GetButtonName(::AutoBoostConfig.trigger_button)));
        return;
    }

    if (msg.find("!mode ") == 0 || msg.find("/mode ") == 0)
    {
        local arg = AB_Trim(raw.slice(6)).tolower();
        if (arg == "key" || arg == "btn" || arg == "manual")
        {
            AutoBoost_ApplyTriggerMode("key");
            ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Trigger mode: \x05KEY\x01 (press %s)",
                AB_GetButtonName(::AutoBoostConfig.trigger_button)));
        }
        else if (arg == "auto")
        {
            AutoBoost_ApplyTriggerMode("auto");
            ClientPrint(speaker, 3, "\x04[AutoBoost]\x01 Trigger mode: \x05AUTO\x01");
        }
        else
        {
            ClientPrint(speaker, 3, "\x04[AutoBoost]\x01 Usage: !mode auto | key");
        }
        return;
    }

    if (msg == "!key" || msg == "/key")
    {
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Key: \x05%s\x01 | Options: e, space, m2, r, shift, ctrl, m1, m3",
            AB_GetButtonName(::AutoBoostConfig.trigger_button)));
        return;
    }

    if (msg.find("!key ") == 0 || msg.find("/key ") == 0)
    {
        local kName = AB_Trim(raw.slice(5));
        local btn   = AB_ParseButton(kName);
        if (btn == null)
        {
            ClientPrint(speaker, 3, "\x04[AutoBoost]\x01 Valid keys: e, space, m2, r, shift, ctrl, m1, m3");
            return;
        }
        ::AutoBoostConfig.trigger_button = btn;
        AutoBoost_ApplyTriggerMode("key");
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Mode set to \x05KEY\x01 (press \x05%s\x01)", AB_GetButtonName(btn)));
        return;
    }

    if (msg == "!lock" || msg == "/lock")
    {
        local count = 0;
        foreach (hB in ::g_aAutoBoostUsers)
        {
            if (hB == null || !hB.IsValid()) continue;
            hB.ValidateScriptScope();
            local sc = hB.GetScriptScope();
            if ("autoboost" in sc && sc.autoboost != null)
            {
                local newYaw = AB_ComputeLockedYaw(hB, speaker);
                local rad    = newYaw * DEG2RAD;
                sc.autoboost.locked_yaw = newYaw;
                sc.autoboost.fwd_x      = cos(rad);
                sc.autoboost.fwd_y      = sin(rad);
                sc.autoboost.angles     = QAngle(sc.autoboost.fixedPitch, newYaw, 0.0);
                hB.SnapEyeAngles(sc.autoboost.angles);
                count++;
            }
        }
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Re-locked yaw on %d booster(s).", count));
        return;
    }

    if (msg == "!cheat" || msg == "/cheat" || msg == "!boostcheat" || msg == "/boostcheat")
    {
        ::AutoBoostConfig.cheat_mode = !::AutoBoostConfig.cheat_mode;
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Cheat mode: \x05%s\x01",
            ::AutoBoostConfig.cheat_mode ? "ON" : "OFF"));
        return;
    }

    if (msg == "!rearm" || msg == "/rearm")
    {
        ::AutoBoostConfig.auto_rearm = !::AutoBoostConfig.auto_rearm;
        if (!::AutoBoostConfig.auto_rearm)
        {
            foreach (e in ::g_aAutoBoostRearm)
            {
                if (e != null && e.booster != null && e.booster.IsValid() && IsPlayerABot(e.booster))
                    CommandABot({ cmd = 3, bot = e.booster });
            }
            ::g_aAutoBoostRearm.clear();
        }
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Auto-rearm: \x05%s\x01",
            ::AutoBoostConfig.auto_rearm ? "ON" : "OFF"));
        return;
    }

    if (msg == "!air" || msg == "/air")
    {
        ::AutoBoostConfig.require_air = !::AutoBoostConfig.require_air;
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Auto trigger: \x05%s\x01",
            ::AutoBoostConfig.require_air ? "AIR ONLY" : "AIR + GROUND"));
        return;
    }

    if (msg == "!dist" || msg == "/dist")
    {
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Spawn dist: auto=%.0fu close=%.0fu far=%.0fu",
            ::AutoBoostConfig.dist, ::AutoBoostConfig.close_dist, ::AutoBoostConfig.far_dist));
        return;
    }

    if (msg.find("!dist ") == 0 || msg.find("/dist ") == 0)
    {
        local v = AB_ParseFloat(raw.slice(6));
        if (v == null || v < 0.0 || v > 200.0)
        {
            ClientPrint(speaker, 3, "\x04[AutoBoost]\x01 Usage: !dist <0 to 200>");
            return;
        }
        ::AutoBoostConfig.dist = v;
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Auto spawn dist set to \x05%.1fu\x01", v));
        return;
    }

    if (msg.find("!cdist ") == 0 || msg.find("/cdist ") == 0)
    {
        local v = AB_ParseFloat(raw.slice(7));
        if (v == null || v < 0.0 || v > 200.0)
        {
            ClientPrint(speaker, 3, "\x04[AutoBoost]\x01 Usage: !cdist <0 to 200>");
            return;
        }
        ::AutoBoostConfig.close_dist = v;
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Close spawn dist set to \x05%.1fu\x01", v));
        return;
    }

    if (msg.find("!fdist ") == 0 || msg.find("/fdist ") == 0)
    {
        local v = AB_ParseFloat(raw.slice(7));
        if (v == null || v < 0.0 || v > 200.0)
        {
            ClientPrint(speaker, 3, "\x04[AutoBoost]\x01 Usage: !fdist <0 to 200>");
            return;
        }
        ::AutoBoostConfig.far_dist = v;
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Far spawn dist set to \x05%.1fu\x01", v));
        return;
    }

    if (msg == "!sdelay" || msg == "/sdelay")
    {
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 sdelay: gl=%.3f bile=%.3f molo=%.3f pipe=%.3f",
            AB_GetSpawnDelay("weapon_grenade_launcher"),
            AB_GetSpawnDelay("weapon_vomitjar"),
            AB_GetSpawnDelay("weapon_molotov"),
            AB_GetSpawnDelay("weapon_pipe_bomb")));
        return;
    }

    if (msg.find("!sdelay ") == 0 || msg.find("/sdelay ") == 0)
    {
        local args = AB_SplitArgs(raw.slice(8));
        if (args.len() < 2)
        {
            ClientPrint(speaker, 3, "\x04[AutoBoost]\x01 Usage: !sdelay <gl|bile|molo|pipe> <seconds>");
            return;
        }
        local wClass = GetWeaponClassFromShort(args[0]);
        local sec    = AB_ParseFloat(args[1]);
        if (wClass == "" || sec == null || sec < 0.0 || sec > 1.0)
        {
            ClientPrint(speaker, 3, "\x04[AutoBoost]\x01 Usage: !sdelay <gl|bile|molo|pipe> <0.0 to 1.0>");
            return;
        }
        ::AutoBoostConfig.spawn_delay[wClass] <- sec;
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 %s spawn_delay set to \x05%.3fs\x01", GetWeaponLabel(wClass), sec));
        return;
    }

    if (msg == "!delay" || msg == "/delay")
    {
        local hz = (1.0 / ::g_flAutoBoostTickDt + 0.5).tointeger();
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Extra delay: \x05%dt\x01 (%.3fs @ %dHz)",
            ::AutoBoostConfig.delay_ticks, ::AutoBoostConfig.delay_ticks * ::g_flAutoBoostTickDt, hz));
        return;
    }

    if (msg.find("!delay ") == 0 || msg.find("/delay ") == 0)
    {
        local t = AB_ParseInt(raw.slice(7));
        if (t == null || t < 0 || t > 66)
        {
            ClientPrint(speaker, 3, "\x04[AutoBoost]\x01 Usage: !delay <0 to 66>");
            return;
        }
        ::AutoBoostConfig.delay_ticks = t;
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 Extra delay set to \x05%dt\x01", t));
        return;
    }

    if (msg == "!cfg" || msg == "/cfg")
    {
        ClientPrint(speaker, 3, format("\x04[AutoBoost]\x01 mode=%s(%s) cheat=%s rearm=%s air=%s dist=%.0f/%.0f/%.0f delay=%dt",
            ::AutoBoostConfig.trigger_mode.toupper(),
            AB_GetButtonName(::AutoBoostConfig.trigger_button),
            ::AutoBoostConfig.cheat_mode ? "ON" : "OFF",
            ::AutoBoostConfig.auto_rearm ? "ON" : "OFF",
            ::AutoBoostConfig.require_air ? "ONLY" : "OFF",
            ::AutoBoostConfig.close_dist,
            ::AutoBoostConfig.dist,
            ::AutoBoostConfig.far_dist,
            ::AutoBoostConfig.delay_ticks));
        return;
    }

    if (msg.find("!gl ") == 0 || msg.find("/gl ") == 0)
        return HandleBoostChatCommand(speaker, "weapon_grenade_launcher", false, raw.slice(4));

    if (msg.find("!bile ") == 0 || msg.find("/bile ") == 0)
        return HandleBoostChatCommand(speaker, "weapon_vomitjar", true, raw.slice(6));

    if (msg.find("!molo ") == 0 || msg.find("/molo ") == 0)
        return HandleBoostChatCommand(speaker, "weapon_molotov", true, raw.slice(6));

    if (msg.find("!pipe ") == 0 || msg.find("/pipe ") == 0)
        return HandleBoostChatCommand(speaker, "weapon_pipe_bomb", true, raw.slice(6));
}

// Clear stale active state from prior versions when reloading
for (local i = ::g_aAutoBoostUsers.len() - 1; i >= 0; i--)
    AutoBoost_CleanupUser(::g_aAutoBoostUsers[i], false, true);
::g_aAutoBoostRearm.clear();

if (!("AutoBoostSayHooked" in getroottable()))
{
    ::AutoBoostSayHooked <- true;
    ::AutoBoostEvents <- {
        OnGameEvent_player_say = function(params)
        {
            OnAutoBoostSay(params);
        }
    };
    __CollectGameEventCallbacks(::AutoBoostEvents);
}

AutoBoost_EnsureThinker();
