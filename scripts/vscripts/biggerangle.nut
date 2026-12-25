// ============================================================================
//  Pitch Yaw (personal use)
// ============================================================================

::AngleConfig <- {
    hud_x           = 0.420,
    hud_y           = 0.415, 
    hud_w           = 0.160,
    hud_h           = 0.065,
    hud_update_rate = 0.015,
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

function GetAngleHUDSlot()
{
    if ("HUD_MID_BOX" in g_ModeScript)
        return g_ModeScript.HUD_MID_BOX;
    return g_ModeScript.HUD_FAR_RIGHT;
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

    local obsMode = NetProps.GetPropInt(localHost, "m_iObserverMode");
    if (obsMode > 0)
    {
        local target = NetProps.GetPropEntity(localHost, "m_hObserverTarget");
        if (target != null && target.IsValid() && target.GetClassname() == "player")
            return target;
    }

    return localHost;
}

function ParseFloatSafe(str)
{
    if (str == null || str == "")
        return null;

    local s = lstrip(rstrip(str));
    if (s == "")
        return null;

    // Validate numeric characters (+, -, digits, decimal point)
    local hasDigit = false;
    for (local i = 0; i < s.len(); i++)
    {
        local c = s[i];
        if (c >= '0' && c <= '9')
        {
            hasDigit = true;
        }
        else if (c != '+' && c != '-' && c != '.')
        {
            return null;
        }
    }

    if (!hasDigit)
        return null;

    try
    {
        return s.tofloat();
    }
    catch (e)
    {
        return null;
    }
}

function SetPlayerEyeAngles(player, newPitch, newYaw)
{
    if (player == null || !player.IsValid())
        return;

    local cur = player.EyeAngles();
    local p = (newPitch != null) ? newPitch : cur.x;
    local y = (newYaw != null) ? newYaw : cur.y;

    // Clamp pitch to valid Source engine bounds [-89, 89]
    if (p > 89.0) p = 89.0;
    if (p < -89.0) p = -89.0;

    player.SnapEyeAngles(QAngle(p, y, 0.0));
}

if (!("AngleOverlay" in getroottable()))
{
    ::AngleOverlay <- {
        enabled = false,
        session = 0
    };
}

::AngleOverlay.Toggle <- function(silent = false)
{
    local ent = null;
    while ((ent = Entities.FindByName(ent, "angle_overlay_thinker")) != null)
    {
        if (ent.IsValid()) ent.Kill();
    }

    local hud = GetSharedHUDTable();

    if (::AngleOverlay.enabled)
    {
        ::AngleOverlay.enabled = false;
        ::AngleOverlay.session++;

        if ("my_angle_overlay" in hud.Fields)
        {
            hud.Fields.my_angle_overlay.flags = g_ModeScript.HUD_FLAG_NOTVISIBLE;
            HUDSetLayout(hud);
        }

        if (!silent) ClientPrint(null, 3, "\x04[Angle Overlay]\x01 Disabled.");
        return;
    }

    local cfg     = ::AngleConfig;
    local hudSlot = GetAngleHUDSlot();
    ::AngleOverlay.enabled = true;
    ::AngleOverlay.session++;
    local currentSession = ::AngleOverlay.session;

    hud.Fields.my_angle_overlay <- {
        slot    = hudSlot,
        dataval = "P: +0.00\nY: +0.00",
        flags   = g_ModeScript.HUD_FLAG_ALIGN_CENTER | g_ModeScript.HUD_FLAG_NOBG
    };

    HUDPlace(hudSlot, cfg.hud_x, cfg.hud_y, cfg.hud_w, cfg.hud_h);
    HUDSetLayout(hud);

    local thinker = SpawnEntityFromTable("info_target", { targetname = "angle_overlay_thinker" });
    thinker.ValidateScriptScope();
    local scope = thinker.GetScriptScope();
    scope.mySession <- currentSession;
    scope.placeTick <- 0;
    scope.lastText  <- "";

    scope.Think <- function()
    {
        if (!::AngleOverlay.enabled || ::AngleOverlay.session != mySession)
        {
            self.Kill();
            return;
        }

        local cfg     = ::AngleConfig;
        local hudSlot = GetAngleHUDSlot();
        local hud     = GetSharedHUDTable();
        local target  = ResolveObservedTarget();

        if (target != null && "my_angle_overlay" in hud.Fields)
        {
            local ang     = target.EyeAngles();
            local newText = format("P: %+.2f\nY: %+.2f", ang.x, ang.y);
            local needLayoutUpdate = false;

            if (newText != lastText)
            {
                lastText = newText;
                hud.Fields.my_angle_overlay.dataval = newText;
                needLayoutUpdate = true;
            }

            placeTick++;
            if (placeTick >= 60)
            {
                placeTick = 0;
                HUDPlace(hudSlot, cfg.hud_x, cfg.hud_y, cfg.hud_w, cfg.hud_h);
                needLayoutUpdate = true;
            }

            if (needLayoutUpdate)
                HUDSetLayout(hud);
        }

        return cfg.hud_update_rate;
    }

    AddThinkToEnt(thinker, "Think");
    if (!silent) ClientPrint(null, 3, "\x04[Angle Overlay]\x01 Enabled.");
}

::AngleOverlay.OnMapReady <- function()
{
    ::AngleOverlay.enabled = false;
    if (::AngleConfig.auto_enable)
        ::AngleOverlay.Toggle(true);
}

::AngleOverlayEvents <- {
    OnGameEvent_player_say = function(params)
    {
        if (!("text" in params)) return;
        local rawMsg  = lstrip(rstrip(params.text));
        local msg     = rawMsg.tolower();
        local speaker = ("userid" in params) ? GetPlayerFromUserID(params.userid) : ResolveObservedTarget();

        if (msg == "!angles" || msg == "/angles" ||
            msg == "!angle"  || msg == "/angle")
        {
            ::AngleOverlay.Toggle();
            return;
        }

        // !p <pitch> or /p <pitch>
        if (msg.find("!p ") == 0 || msg.find("/p ") == 0)
        {
            local val = ParseFloatSafe(rawMsg.slice(3));
            if (val != null && speaker != null && speaker.IsValid())
            {
                SetPlayerEyeAngles(speaker, val, null);
                local ang = speaker.EyeAngles();
                ClientPrint(speaker, 3, format("\x04[Angle]\x01 Pitch set to \x05%+.2f\x01 (Yaw: \x05%+.2f\x01)", ang.x, ang.y));
            }
            else
            {
                ClientPrint(speaker, 3, "\x04[Angle]\x01 Usage: \x05!p <pitch>\x01 (e.g., !p -30.5)");
            }
            return;
        }

        // !y <yaw> or /y <yaw>
        if (msg.find("!y ") == 0 || msg.find("/y ") == 0)
        {
            local val = ParseFloatSafe(rawMsg.slice(3));
            if (val != null && speaker != null && speaker.IsValid())
            {
                SetPlayerEyeAngles(speaker, null, val);
                local ang = speaker.EyeAngles();
                ClientPrint(speaker, 3, format("\x04[Angle]\x01 Yaw set to \x05%+.2f\x01 (Pitch: \x05%+.2f\x01)", ang.y, ang.x));
            }
            else
            {
                ClientPrint(speaker, 3, "\x04[Angle]\x01 Usage: \x05!y <yaw>\x01 (e.g., !y 90)");
            }
            return;
        }

        // !py <pitch> <yaw> or /py <pitch> <yaw>
        if (msg.find("!py ") == 0 || msg.find("/py ") == 0)
        {
            local parts = split(rawMsg.slice(4), " ");
            if (parts.len() >= 2)
            {
                local pVal = ParseFloatSafe(parts[0]);
                local yVal = ParseFloatSafe(parts[1]);
                if (pVal != null && yVal != null && speaker != null && speaker.IsValid())
                {
                    SetPlayerEyeAngles(speaker, pVal, yVal);
                    local ang = speaker.EyeAngles();
                    ClientPrint(speaker, 3, format("\x04[Angle]\x01 Set Pitch: \x05%+.2f\x01, Yaw: \x05%+.2f", ang.x, ang.y));
                    return;
                }
            }
            ClientPrint(speaker, 3, "\x04[Angle]\x01 Usage: \x05!py <pitch> <yaw>\x01 (e.g., !py -15 180)");
            return;
        }
    }
};

if (!("AngleOverlayEventsRegistered" in getroottable()))
{
    ::AngleOverlayEventsRegistered <- true;
    __CollectGameEventCallbacks(::AngleOverlayEvents);
}

// Auto-enable immediately on script_execute if a player is already spawned in the map
if (::AngleConfig.auto_enable && ResolveObservedTarget() != null)
{
    ::AngleOverlay.OnMapReady();
}