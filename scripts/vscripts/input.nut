// ============================================================================
//  L4D2 Input Overlay (27 Dec 2027)
// ============================================================================


// ============================================================================
// Customize HUD here
::InputConfig <- {
    hud_x           = 0.320,
    hud_y           = 0.560,
    hud_w           = 0.360,
    hud_h           = 0.110,
    hud_update_rate = 0.015,
    jump_hold_sec   = 0.10,
    keystyle        = "full", // "full" or "compact" (toggle with !keystyle)
    auto_enable     = true
};
// ============================================================================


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

    local obsMode = NetProps.GetPropInt(localHost, "m_iObserverMode");
    if (obsMode > 0)
    {
        local target = NetProps.GetPropEntity(localHost, "m_hObserverTarget");
        if (target != null && target.IsValid() && target.GetClassname() == "player")
            return target;
    }

    return localHost;
}

const IN_ATTACK    = 1;
const IN_JUMP      = 2;
const IN_DUCK      = 4;
const IN_FORWARD   = 8;
const IN_BACK      = 16;
const IN_USE       = 32;
const IN_MOVELEFT  = 512;
const IN_MOVERIGHT = 1024;
const IN_ATTACK2   = 2048;
const IN_SPEED     = 131072;

if (!("InputOverlay" in getroottable()))
{
    ::InputOverlay <- {
        enabled       = false,
        session       = 0,
        jumpHoldUntil = array(33, 0.0)
    };
}

function FormatKeySlot(active, label)
{
    if (active)
        return format("[%s]", label);

    local len = label.len();
    if (len == 1) return "  -  ";
    if (len == 2) return "  --  ";
    if (len == 4) return "  ----  ";
    return "  -----  ";
}

function BuildInputDisplay(buttons, jumpActive, yawDiff)
{
    local kW     = FormatKeySlot((buttons & IN_FORWARD) != 0, "W");
    local kA     = FormatKeySlot((buttons & IN_MOVELEFT) != 0, "A");
    local kS     = FormatKeySlot((buttons & IN_BACK) != 0, "S");
    local kD     = FormatKeySlot((buttons & IN_MOVERIGHT) != 0, "D");
    local kDuck  = FormatKeySlot((buttons & IN_DUCK) != 0, "CTRL");
    local kJump  = FormatKeySlot(jumpActive, "SPACE");

    local turnL = (yawDiff > 0.35) ? "<" : " ";
    local turnR = (yawDiff < -0.35) ? ">" : " ";

    if (::InputConfig.keystyle == "compact")
    {
        local line1 = format("     %s", kW);
        local line2 = format("%s %s %s %s %s   %s  %s", turnL, kA, kS, kD, turnR, kDuck, kJump);
        return format("%s\n%s", line1, line2);
    }

    local kUse   = FormatKeySlot((buttons & IN_USE) != 0, "E");
    local kM1    = FormatKeySlot((buttons & IN_ATTACK) != 0, "M1");
    local kM2    = FormatKeySlot((buttons & IN_ATTACK2) != 0, "M2");
    local kShift = FormatKeySlot((buttons & IN_SPEED) != 0, "SHIFT");

    local line1 = format("     %s %s    %s    %s %s", kW, kS, kUse, kM1, kM2);
    local line2 = format("%s %s %s %s   %s %s %s", turnL, kA, kD, turnR, kShift, kDuck, kJump);

    return format("%s\n%s", line1, line2);
}

::InputOverlay.Toggle <- function(silent = false)
{
    local ent = null;
    while ((ent = Entities.FindByName(ent, "input_overlay_thinker")) != null)
    {
        if (ent.IsValid()) ent.Kill();
    }

    local hud = GetSharedHUDTable();

    if (::InputOverlay.enabled)
    {
        ::InputOverlay.enabled = false;
        ::InputOverlay.session++;

        if ("my_input_overlay" in hud.Fields)
        {
            hud.Fields.my_input_overlay.flags = g_ModeScript.HUD_FLAG_NOTVISIBLE;
            HUDSetLayout(hud);
        }

        if (!silent) ClientPrint(null, 3, "\x04[Input Overlay]\x01 Disabled.");
        return;
    }

    local cfg = ::InputConfig;
    ::InputOverlay.enabled = true;
    ::InputOverlay.session++;
    local currentSession = ::InputOverlay.session;

    hud.Fields.my_input_overlay <- {
        slot    = g_ModeScript.HUD_MID_BOT,
        dataval = BuildInputDisplay(0, false, 0.0),
        flags   = g_ModeScript.HUD_FLAG_ALIGN_CENTER | g_ModeScript.HUD_FLAG_NOBG
    };

    HUDPlace(g_ModeScript.HUD_MID_BOT, cfg.hud_x, cfg.hud_y, cfg.hud_w, cfg.hud_h);
    HUDSetLayout(hud);

    local thinker = SpawnEntityFromTable("info_target", { targetname = "input_overlay_thinker" });
    thinker.ValidateScriptScope();
    local scope = thinker.GetScriptScope();
    scope.mySession  <- currentSession;
    scope.placeTick  <- 0;
    scope.lastYaw    <- null;
    scope.lastTarget <- null;
    scope.lastText   <- "";

    scope.Think <- function()
    {
        if (!::InputOverlay.enabled || ::InputOverlay.session != mySession)
        {
            self.Kill();
            return;
        }

        local st     = ::InputOverlay;
        local cfg    = ::InputConfig;
        local hud    = GetSharedHUDTable();
        local now    = Time();
        local target = ResolveObservedTarget();

        if (target != null && "my_input_overlay" in hud.Fields)
        {
            if (target != lastTarget)
            {
                lastTarget = target;
                lastYaw    = null;
            }

            local idx        = target.GetEntityIndex();
            local buttons    = NetProps.GetPropInt(target, "m_nButtons");
            local jumpActive = ((buttons & IN_JUMP) != 0) || (now < st.jumpHoldUntil[idx]);

            local curYaw  = target.EyeAngles().y;
            local yawDiff = 0.0;
            if (lastYaw != null)
            {
                yawDiff = curYaw - lastYaw;
                if (yawDiff > 180.0)  yawDiff -= 360.0;
                if (yawDiff < -180.0) yawDiff += 360.0;
            }
            lastYaw = curYaw;

            local newText = BuildInputDisplay(buttons, jumpActive, yawDiff);
            local needLayoutUpdate = false;

            if (newText != lastText)
            {
                lastText = newText;
                hud.Fields.my_input_overlay.dataval = newText;
                needLayoutUpdate = true;
            }

            placeTick++;
            if (placeTick >= 40)
            {
                placeTick = 0;
                HUDPlace(g_ModeScript.HUD_MID_BOT, cfg.hud_x, cfg.hud_y, cfg.hud_w, cfg.hud_h);
                needLayoutUpdate = true;
            }

            if (needLayoutUpdate)
                HUDSetLayout(hud);
        }

        return cfg.hud_update_rate;
    }

    AddThinkToEnt(thinker, "Think");
    if (!silent) ClientPrint(null, 3, "\x04[Input Overlay]\x01 Enabled.");
}

::InputOverlay.OnMapReady <- function()
{
    ::InputOverlay.enabled = false;
    if (::InputConfig.auto_enable)
        ::InputOverlay.Toggle(true);
}

::InputOverlayEvents <- {
    OnGameEvent_player_jump = function(params)
    {
        if (!("userid" in params)) return;
        local player = GetPlayerFromUserID(params.userid);
        if (player != null && player.IsValid())
        {
            local idx = player.GetEntityIndex();
            ::InputOverlay.jumpHoldUntil[idx] = Time() + ::InputConfig.jump_hold_sec;
        }
    },

    OnGameEvent_player_say = function(params)
    {
        if (!("text" in params)) return;
        local msg     = lstrip(rstrip(params.text)).tolower();
        local speaker = ("userid" in params) ? GetPlayerFromUserID(params.userid) : null;

        if (msg == "!keys" || msg == "/keys" ||
            msg == "!inputs" || msg == "/inputs" ||
            msg == "!keyoverlay" || msg == "/keyoverlay")
        {
            ::InputOverlay.Toggle();
            return;
        }

        if (msg == "!keystyle" || msg == "/keystyle")
        {
            ::InputConfig.keystyle = (::InputConfig.keystyle == "full") ? "compact" : "full";
            ClientPrint(speaker, 3, format("\x04[Input Overlay]\x01 Key layout switched to: \x05%s", ::InputConfig.keystyle));

            if (::InputOverlay.enabled)
            {
                local hud = GetSharedHUDTable();
                if ("my_input_overlay" in hud.Fields)
                {
                    hud.Fields.my_input_overlay.dataval = BuildInputDisplay(0, false, 0.0);
                    HUDSetLayout(hud);
                }
            }
            return;
        }
    }
};

if (!("InputOverlayEventsRegistered" in getroottable()))
{
    ::InputOverlayEventsRegistered <- true;
    __CollectGameEventCallbacks(::InputOverlayEvents);
}

// Auto-enable immediately on script_execute if a player is already spawned in the map
if (::InputConfig.auto_enable && ResolveObservedTarget() != null)
{
    ::InputOverlay.OnMapReady();
}