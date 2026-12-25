// ============================================================================
//  L4D2 Bhop & Velocity Tracker (VScript - TAS Kit + Spectator/Demo + Takeoff)
// ============================================================================

::BhopConfig <- {
    hud_x           = 0.740,
    hud_y           = 0.755,
    hud_w           = 0.235,
    hud_h           = 0.150,
    hud_update_rate = 0.025,
    max_ground_sec  = 0.08,   // ~2 ticks on 30-tick: allows crouch hops, rejects running steps
    min_init_speed  = 200,    // Must be near full sprint (220) to start a bhop chain
    min_bhop_speed  = 235,    // Must stay faster than normal run speed (220) to count
    auto_enable     = true
};

function GetSharedHUDTable()
{
    if ("g_ModeScript" in getroottable() && "HUDTable" in g_ModeScript && g_ModeScript.HUDTable != null && "Fields" in g_ModeScript.HUDTable)
        return g_ModeScript.HUDTable;

    if (!("MasterHUD" in getroottable()))
        ::MasterHUD <- { Fields = {} };

    g_ModeScript.HUDTable <- ::MasterHUD;
    return ::MasterHUD;
}

function ResolveObservedTarget()
{
    local localHost = null;
    local p = null;

    while ((p = Entities.FindByClassname(p, "player")) != null)
    {
        if (p.IsValid() && !IsPlayerABot(p))
        {
            localHost = p;
            break;
        }
    }

    if (localHost == null)
        return null;

    // Support spectating teammates/bots and local demo playback (m_iObserverMode > 0)
    local obsMode = NetProps.GetPropInt(localHost, "m_iObserverMode");
    if (obsMode > 0)
    {
        local target = NetProps.GetPropEntity(localHost, "m_hObserverTarget");
        if (target != null && target.IsValid() && target.GetClassname() == "player")
            return target;
    }

    return localHost;
}

const FL_ONGROUND     = 1;
const MOVETYPE_WALK   = 2;
const MOVETYPE_NOCLIP = 8;

if (!("BhopTracker" in getroottable()))
{
    ::BhopTracker <- {
        enabled       = false,
        session       = 0,
        chatMilestone = 5,
        chatEndMin    = 3,
        streak        = array(33, 0),
        bestStreak    = array(33, 0),
        prevSpeed     = array(33, 0),
        jumpSpeed     = array(33, 0),
        jumpDelta     = array(33, 0),
        prevVelZ      = array(33, 0.0),
        sessionPeak   = array(33, 0),
        streakPeak    = array(33, 0),
        landTime      = array(33, 0.0),
        wasOnGround   = array(33, true),
        inChain       = array(33, false)
    };
}

function ParseChatCommandInt(msg, prefixes)
{
    foreach (prefix in prefixes)
    {
        if (msg.find(prefix) == 0)
        {
            if (msg.len() == prefix.len())
                return { matched = true, val = null };

            local nextChar = msg[prefix.len()];
            if (nextChar != ' ' && nextChar != '\t')
                continue;

            local argStr = lstrip(rstrip(msg.slice(prefix.len())));
            if (argStr.len() == 0)
                return { matched = true, val = null };

            for (local i = 0; i < argStr.len(); i++)
            {
                local c = argStr[i];
                if (c < '0' || c > '9')
                    return { matched = true, val = null };
            }

            return { matched = true, val = argStr.tointeger() };
        }
    }

    return { matched = false, val = null };
}

function FormatJumpLine(idx)
{
    local st   = ::BhopTracker;
    local jSpd = st.jumpSpeed[idx];

    if (jSpd <= 0)
        return "JUMP: 0  |  GAIN +0";

    local diff = st.jumpDelta[idx];
    if (diff >= 0)
        return format("JUMP: %d  |  GAIN +%d", jSpd, diff);
    else
        return format("JUMP: %d  |  LOST %d", jSpd, diff);
}

function ResetPlayerBhop(player, reason, announce = true)
{
    if (player == null || !player.IsValid())
        return;

    local idx = player.GetEntityIndex();
    local st  = ::BhopTracker;

    if (announce && st.chatEndMin > 0 && st.streak[idx] >= st.chatEndMin)
    {
        ClientPrint(
            player,
            3,
            format("\x04[Bhop]\x01 Streak ended (%s): \x05%d bhops\x01 | Peak: \x05%d vel", reason, st.streak[idx], st.streakPeak[idx])
        );
    }

    st.streak[idx]     = 0;
    st.prevSpeed[idx]  = 0;
    st.jumpDelta[idx]  = 0;
    st.streakPeak[idx] = 0;
    st.landTime[idx]   = 0.0;
    st.inChain[idx]    = false;
}

function ResetTrackerRecords(player = null)
{
    local st = ::BhopTracker;

    if (player != null && player.IsValid())
    {
        local idx = player.GetEntityIndex();
        st.streak[idx]      = 0;
        st.bestStreak[idx]  = 0;
        st.prevSpeed[idx]   = 0;
        st.jumpSpeed[idx]   = 0;
        st.jumpDelta[idx]   = 0;
        st.sessionPeak[idx] = 0;
        st.streakPeak[idx]  = 0;
        st.landTime[idx]    = 0.0;
        st.inChain[idx]     = false;

        ClientPrint(player, 3, "\x04[Bhop Tracker]\x01 Peak velocity and best streak reset to 0.");
    }
    else
    {
        for (local i = 0; i < 33; i++)
        {
            st.streak[i]      = 0;
            st.bestStreak[i]  = 0;
            st.prevSpeed[i]   = 0;
            st.jumpSpeed[i]   = 0;
            st.jumpDelta[i]   = 0;
            st.sessionPeak[i] = 0;
            st.streakPeak[i]  = 0;
            st.landTime[i]    = 0.0;
            st.inChain[i]     = false;
        }

        ClientPrint(null, 3, "\x04[Bhop Tracker]\x01 Peak velocity and best streak reset to 0.");
    }

    local hud = GetSharedHUDTable();
    if (st.enabled && "my_bhop_tracker" in hud.Fields)
    {
        hud.Fields.my_bhop_tracker.dataval = "VEL: 0  |  PEAK: 0\nJUMP: 0  |  GAIN +0\nBHOP: 0  |  BEST: 0";
        HUDSetLayout(hud);
    }
}

function RecordJumpSnapshot(player, speed)
{
    local idx = player.GetEntityIndex();
    local st  = ::BhopTracker;

    if (st.jumpSpeed[idx] > 0)
        st.jumpDelta[idx] = speed - st.jumpSpeed[idx];
    else
        st.jumpDelta[idx] = 0;

    st.jumpSpeed[idx] = speed;
}

function OnPlayerJumpTriggered(player)
{
    if (player == null || !player.IsValid())
        return;

    local moveType = NetProps.GetPropInt(player, "m_MoveType");
    if (NetProps.GetPropInt(player, "m_lifeState") != 0 ||
        NetProps.GetPropInt(player, "m_isIncapacitated") != 0 ||
        moveType != MOVETYPE_WALK)
        return;

    local idx   = player.GetEntityIndex();
    local st    = ::BhopTracker;
    local cfg   = ::BhopConfig;
    local vel   = player.GetVelocity();
    local speed = sqrt(vel.x * vel.x + vel.y * vel.y).tointeger();

    st.wasOnGround[idx] = false;
    st.landTime[idx]    = 0.0;

    RecordJumpSnapshot(player, speed);

    if (!st.inChain[idx])
    {
        if (speed >= cfg.min_init_speed)
        {
            st.inChain[idx]    = true;
            st.streak[idx]     = 0;
            st.prevSpeed[idx]  = speed;
            st.streakPeak[idx] = speed;
        }
        return;
    }

    if (speed < cfg.min_bhop_speed)
    {
        ResetPlayerBhop(player, format("Too Slow (%d)", speed), true);

        if (speed >= cfg.min_init_speed)
        {
            st.inChain[idx]    = true;
            st.prevSpeed[idx]  = speed;
            st.streakPeak[idx] = speed;
        }
        return;
    }

    local delta = speed - st.prevSpeed[idx];
    st.streak[idx]++;
    st.prevSpeed[idx] = speed;

    if (speed > st.streakPeak[idx])          st.streakPeak[idx]  = speed;
    if (speed > st.sessionPeak[idx])         st.sessionPeak[idx] = speed;
    if (st.streak[idx] > st.bestStreak[idx]) st.bestStreak[idx]  = st.streak[idx];

    if (!IsPlayerABot(player) && st.chatMilestone > 0 && st.streak[idx] % st.chatMilestone == 0)
    {
        local coloredDelta = (delta >= 0)
            ? format("\x05+%d\x01", delta)
            : format("\x04%d\x01", delta);

        ClientPrint(
            player,
            3,
            format("\x04[Bhop]\x01 %d Streak! | Jump Vel: \x05%d\x01 (%s)", st.streak[idx], speed, coloredDelta)
        );
    }
}

::BhopTracker.Toggle <- function(silent = false)
{
    local ent = null;
    while ((ent = Entities.FindByName(ent, "bhop_tracker_thinker")) != null)
    {
        if (ent.IsValid()) ent.Kill();
    }

    local hud = GetSharedHUDTable();

    if (::BhopTracker.enabled)
    {
        ::BhopTracker.enabled = false;
        ::BhopTracker.session++;

        if ("my_bhop_tracker" in hud.Fields)
        {
            hud.Fields.my_bhop_tracker.flags = g_ModeScript.HUD_FLAG_NOTVISIBLE;
            HUDSetLayout(hud);
        }

        if (!silent) ClientPrint(null, 3, "\x04[Bhop Tracker]\x01 Disabled.");
        return;
    }

    foreach (staleKey in ["my_bhop_tracker", "my_bhop_gain", "my_bhop_lost", "bhop1", "bhop2", "bhop3"])
    {
        if (staleKey in hud.Fields)
            delete hud.Fields[staleKey];
    }

    local cfg = ::BhopConfig;
    ::BhopTracker.enabled = true;
    ::BhopTracker.session++;
    local currentSession = ::BhopTracker.session;

    hud.Fields.my_bhop_tracker <- {
        slot    = g_ModeScript.HUD_RIGHT_BOT,
        dataval = "VEL: 0  |  PEAK: 0\nJUMP: 0  |  GAIN +0\nBHOP: 0  |  BEST: 0",
        flags   = g_ModeScript.HUD_FLAG_ALIGN_LEFT | g_ModeScript.HUD_FLAG_NOBG
    };

    HUDPlace(g_ModeScript.HUD_RIGHT_BOT, cfg.hud_x, cfg.hud_y, cfg.hud_w, cfg.hud_h);
    HUDSetLayout(hud);

    local thinker = SpawnEntityFromTable("info_target", { targetname = "bhop_tracker_thinker" });
    thinker.ValidateScriptScope();
    local scope = thinker.GetScriptScope();
    scope.mySession <- currentSession;
    scope.placeTick <- 0;

    scope.Think <- function()
    {
        if (!::BhopTracker.enabled || ::BhopTracker.session != mySession)
        {
            self.Kill();
            return;
        }

        local st  = ::BhopTracker;
        local cfg = ::BhopConfig;
        local hud = GetSharedHUDTable();
        local now = Time();
        local p   = null;

        // Track all players/bots so demo playback and spectator switching have full history
        while ((p = Entities.FindByClassname(p, "player")) != null)
        {
            if (!p.IsValid()) continue;

            local idx      = p.GetEntityIndex();
            local vel      = p.GetVelocity();
            local speed    = sqrt(vel.x * vel.x + vel.y * vel.y).tointeger();
            local onGround = (NetProps.GetPropInt(p, "m_fFlags") & FL_ONGROUND) != 0;
            local moveType = NetProps.GetPropInt(p, "m_MoveType");

            if (NetProps.GetPropInt(p, "m_lifeState") != 0 ||
                NetProps.GetPropInt(p, "m_isIncapacitated") != 0 ||
                moveType != MOVETYPE_WALK)
            {
                if (st.inChain[idx])
                    ResetPlayerBhop(p, (moveType != MOVETYPE_WALK) ? "Noclip/Ladder" : "Incapacitated", false);
                st.wasOnGround[idx] = onGround;
                st.prevVelZ[idx]    = vel.z;
                continue;
            }

            // Detect takeoff in demo playback (where player_jump event may not fire) or ramp bounces
            if (!onGround && st.wasOnGround[idx] && vel.z > 0.0)
            {
                OnPlayerJumpTriggered(p);
            }
            else if (!onGround && vel.z > 0.0 && st.prevVelZ[idx] < 0.0)
            {
                RecordJumpSnapshot(p, speed);
            }
            st.prevVelZ[idx] = vel.z;

            if (onGround)
            {
                if (!st.wasOnGround[idx])
                {
                    st.wasOnGround[idx] = true;
                    st.landTime[idx]    = now;
                }
                else if (st.inChain[idx] && st.landTime[idx] > 0.0 && (now - st.landTime[idx]) >= cfg.max_ground_sec)
                {
                    ResetPlayerBhop(p, "Stopped", !IsPlayerABot(p));
                }
            }
            else
            {
                st.wasOnGround[idx] = false;
                st.landTime[idx]    = 0.0;

                if (st.inChain[idx] && st.streak[idx] >= 1)
                {
                    if (speed > st.streakPeak[idx])  st.streakPeak[idx]  = speed;
                    if (speed > st.sessionPeak[idx]) st.sessionPeak[idx] = speed;
                }
            }
        }

        local target = ResolveObservedTarget();
        if (target != null && "my_bhop_tracker" in hud.Fields)
        {
            local idx       = target.GetEntityIndex();
            local vel       = target.GetVelocity();
            local liveSpeed = sqrt(vel.x * vel.x + vel.y * vel.y).tointeger();
            local moveType  = NetProps.GetPropInt(target, "m_MoveType");

            local line1 = (moveType == MOVETYPE_NOCLIP)
                ? format("VEL: %d  |  NOCLIP", liveSpeed)
                : format("VEL: %d  |  PEAK: %d", liveSpeed, st.sessionPeak[idx]);
            local line2 = FormatJumpLine(idx);
            local line3 = format("BHOP: %d  |  BEST: %d", st.streak[idx], st.bestStreak[idx]);

            hud.Fields.my_bhop_tracker.dataval = format("%s\n%s\n%s", line1, line2, line3);

            placeTick++;
            if (placeTick >= 30)
            {
                placeTick = 0;
                HUDPlace(g_ModeScript.HUD_RIGHT_BOT, cfg.hud_x, cfg.hud_y, cfg.hud_w, cfg.hud_h);
            }

            HUDSetLayout(hud);
        }

        return cfg.hud_update_rate;
    }

    AddThinkToEnt(thinker, "Think");
    if (!silent) ClientPrint(null, 3, "\x04[Bhop Tracker]\x01 Enabled.");
}

::BhopTrackerEvents <- {
    OnGameEvent_player_jump = function(params)
    {
        if (!("userid" in params)) return;
        local player = GetPlayerFromUserID(params.userid);
        OnPlayerJumpTriggered(player);
    },

    OnGameEvent_player_say = function(params)
    {
        if (!("text" in params)) return;
        local msg     = lstrip(rstrip(params.text)).tolower();
        local speaker = ("userid" in params) ? GetPlayerFromUserID(params.userid) : null;

        if (msg == "!bhoptracker" || msg == "/bhoptracker" ||
            msg == "!tracker"     || msg == "/tracker")
        {
            ::BhopTracker.Toggle();
            return;
        }

        if (msg == "!resettracker" || msg == "/resettracker")
        {
            ResetTrackerRecords(speaker);
            return;
        }

        local everyRes = ParseChatCommandInt(msg, ["!bhoptrackevery", "/bhoptrackevery", "!trackevery", "/trackevery"]);
        if (everyRes.matched)
        {
            if (everyRes.val != null)
            {
                ::BhopTracker.chatMilestone = everyRes.val;
                if (everyRes.val == 0)
                    ClientPrint(speaker, 3, "\x04[Bhop Tracker]\x01 Chat milestone announcements \x05" + "disabled\x01.");
                else
                    ClientPrint(speaker, 3, format("\x04[Bhop Tracker]\x01 Chat milestone set to every \x05%d\x01 bhops.", everyRes.val));
            }
            else
            {
                ClientPrint(speaker, 3, format("\x04[Bhop Tracker]\x01 Usage: !trackevery <number> (Current: \x05%d\x01, 0 = off)", ::BhopTracker.chatMilestone));
            }
            return;
        }

        local minRes = ParseChatCommandInt(msg, ["!bhoptrackmin", "/bhoptrackmin", "!trackmin", "/trackmin"]);
        if (minRes.matched)
        {
            if (minRes.val != null)
            {
                ::BhopTracker.chatEndMin = minRes.val;
                if (minRes.val == 0)
                    ClientPrint(speaker, 3, "\x04[Bhop Tracker]\x01 Streak-end chat summary \x05" + "disabled\x01.");
                else
                    ClientPrint(speaker, 3, format("\x04[Bhop Tracker]\x01 Streak-end summary minimum set to \x05%d\x01 bhops.", minRes.val));
            }
            else
            {
                ClientPrint(speaker, 3, format("\x04[Bhop Tracker]\x01 Usage: !trackmin <number> (Current: \x05%d\x01, 0 = off)", ::BhopTracker.chatEndMin));
            }
            return;
        }
    }
};
__CollectGameEventCallbacks(::BhopTrackerEvents);

::BhopTracker.OnMapReady <- function()
{
    if (::BhopTracker.enabled)
    {
        ::BhopTracker.enabled = false;
        ::BhopTracker.Toggle(true);
    }
    else if (::BhopConfig.auto_enable)
    {
        ::BhopTracker.Toggle();
    }
}