// ============================================================================
//  L4D2 Distance Checker & Auto-Threshold Announcer
// ============================================================================

if (!("DistTracker" in getroottable()))
{
    ::DistTracker <- {
        autoEnabled = true,
        session     = 0,
        lastZone    = {}
    };
}

function GetSurvivorCharName(ent)
{
    if (ent == null || !ent.IsValid())
        return "Unknown";

    local charIdx = NetProps.GetPropInt(ent, "m_survivorCharacter");
    switch (charIdx)
    {
        case 0: return "Nick";
        case 1: return "Rochelle";
        case 2: return "Coach";
        case 3: return "Ellis";
        case 4: return "Bill";
        case 5: return "Zoey";
        case 6: return "Francis";
        case 7: return "Louis";
    }

    local mdl = ent.GetModelName().tolower();
    if (mdl.find("gambler") != null)   return "Nick";
    if (mdl.find("producer") != null)  return "Rochelle";
    if (mdl.find("coach") != null)     return "Coach";
    if (mdl.find("mechanic") != null)  return "Ellis";
    if (mdl.find("namvet") != null)    return "Bill";
    if (mdl.find("teenangst") != null) return "Zoey";
    if (mdl.find("biker") != null)     return "Francis";
    if (mdl.find("manager") != null)   return "Louis";

    return ent.GetPlayerName();
}

function ResolveLocalHost()
{
    local p = null;
    while ((p = Entities.FindByClassname(p, "player")) != null)
    {
        if (p.IsValid() && !IsPlayerABot(p))
            return p;
    }
    return null;
}

function ResolveControlledSurvivor(player)
{
    if (player == null || !player.IsValid())
        return null;

    if (NetProps.GetPropInt(player, "m_iTeamNum") == 1)
    {
        local uid = player.GetPlayerUserId();
        local bot = null;
        while ((bot = Entities.FindByClassname(bot, "player")) != null)
        {
            if (bot.IsValid() && IsPlayerABot(bot) && NetProps.GetPropInt(bot, "m_iTeamNum") == 2)
            {
                if (NetProps.GetPropInt(bot, "m_humanSpectatorUserID") == uid)
                    return bot;
            }
        }
    }

    return player;
}

function GetSurvivorEntries(viewer)
{
    local list = [];
    local viewerEnt = ResolveControlledSurvivor(viewer);
    if (viewerEnt == null || !viewerEnt.IsValid())
        return list;

    local viewerPos = viewerEnt.GetOrigin();
    local p = null;

    while ((p = Entities.FindByClassname(p, "player")) != null)
    {
        if (!p.IsValid() || p == viewerEnt)
            continue;

        if (NetProps.GetPropInt(p, "m_iTeamNum") != 2)
            continue;

        local charName = GetSurvivorCharName(p);
        local controllerName = "";

        if (IsPlayerABot(p))
        {
            local specUserId = NetProps.GetPropInt(p, "m_humanSpectatorUserID");
            local idleOwner  = (specUserId > 0) ? GetPlayerFromUserID(specUserId) : null;

            if (idleOwner != null && idleOwner.IsValid())
                controllerName = idleOwner.GetPlayerName() + " [IDLE]";
            else
                controllerName = "BOT";
        }
        else
        {
            controllerName = p.GetPlayerName();
        }

        local dist3D = (p.GetOrigin() - viewerPos).Length();
        local key    = charName + "_" + p.GetEntityIndex();

        list.append({
            key        = key,
            charName   = charName,
            controller = controllerName,
            dist3D     = dist3D
        });
    }

    return list;
}

function PrintAllDistances(viewer)
{
    local targetViewer = (viewer != null && viewer.IsValid()) ? viewer : ResolveLocalHost();
    if (targetViewer == null)
        return;

    local entries = GetSurvivorEntries(targetViewer);
    if (entries.len() == 0)
    {
        ClientPrint(targetViewer, 3, "\x04[Dist]\x01 No other survivors found.");
        return;
    }

    foreach (entry in entries)
    {
        ClientPrint(
            targetViewer,
            3,
            format("\x05%.1f\x01 units away from \x04%s\x01 (%s)", entry.dist3D, entry.charName, entry.controller)
        );
    }
}

function OnDistPlayerSay(params)
{
    if (!("text" in params))
        return;

    local msg = lstrip(rstrip(params.text)).tolower();
    local speaker = null;

    if ("userid" in params && params.userid > 0)
        speaker = GetPlayerFromUserID(params.userid);
    if (speaker == null || !speaker.IsValid())
        speaker = ResolveLocalHost();

    if (msg == "!dist" || msg == "/dist")
    {
        PrintAllDistances(speaker);
        return;
    }

    if (msg == "!autodist" || msg == "/autodist")
    {
        ::DistTracker.autoEnabled = !::DistTracker.autoEnabled;
        ::DistTracker.lastZone.clear();

        if (::DistTracker.autoEnabled)
            ClientPrint(speaker, 3, "\x04[AutoDist]\x01 Enabled");
        else
            ClientPrint(speaker, 3, "\x04[AutoDist]\x01 Disabled");
        return;
    }
}

::DistTracker.StartMonitor <- function()
{
    local old = null;
    while ((old = Entities.FindByName(old, "dist_tracker_thinker")) != null)
    {
        if (old.IsValid()) old.Kill();
    }

    ::DistTracker.session++;
    ::DistTracker.lastZone.clear();
    local mySession = ::DistTracker.session;

    local thinker = SpawnEntityFromTable("info_target", { targetname = "dist_tracker_thinker" });
    thinker.ValidateScriptScope();
    local scope = thinker.GetScriptScope();
    scope.mySession <- mySession;

    scope.Think <- function()
    {
        if (::DistTracker.session != mySession)
        {
            self.Kill();
            return;
        }

        if (::DistTracker.autoEnabled)
        {
            local host = ResolveLocalHost();
            if (host != null && host.IsValid())
            {
                local entries = GetSurvivorEntries(host);
                foreach (entry in entries)
                {
                    local isUnder1500 = (entry.dist3D < 1500.0);
                    local key = entry.key;

                    if (!(key in ::DistTracker.lastZone))
                    {
                        ::DistTracker.lastZone[key] <- isUnder1500;
                    }
                    else if (::DistTracker.lastZone[key] != isUnder1500)
                    {
                        ::DistTracker.lastZone[key] = isUnder1500;
                        ClientPrint(
                            host,
                            3,
                            format("\x05%.1f\x01 units away from \x04%s\x01 (%s)", entry.dist3D, entry.charName, entry.controller)
                        );
                    }
                }
            }
        }

        return 0.1;
    }

    AddThinkToEnt(thinker, "Think");
}

if (!("DistSayHooked" in getroottable()))
{
    ::DistSayHooked <- true;
    ::DistChatEvents <- {
        OnGameEvent_player_say = function(params)
        {
            OnDistPlayerSay(params);
        }
    };
    __CollectGameEventCallbacks(::DistChatEvents);
    ListenToGameEvent("player_say", ::DistChatEvents.OnGameEvent_player_say, ::DistChatEvents);
}

::DistTracker.StartMonitor();
