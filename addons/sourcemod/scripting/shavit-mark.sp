/*
 * shavit's Surf Timer - Mark
 * by: SlidyBat, Ciallo-Ani, KikI
 *
 * Ping mark implementation reference: https://github.com/DeadSurfer/trikz/blob/main/pingmark.sp
 *
 * This file is part of shavit's Surf Timer (https://github.com/shavitush/bhoptimer)
 *
 *
 * This program is free software; you can redistribute it and/or modify it under
 * the terms of the GNU General Public License, version 3.0, as published by the
 * Free Software Foundation.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT
 * ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more
 * details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program.  If not, see <http://www.gnu.org/licenses/>.
 *
 */

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <clientprefs>
#include <convar_class>
#include <shavit>

#pragma newdecls required
#pragma semicolon 1

#define DECAL_LIMIT      192    // r_decals is 200 by default in cs:s I wish we could've use clientcommand to change it

#define MENU_PAINT       1
#define MENU_PING        2

#define RESPONSE_ACCEPT  1
#define RESPONSE_DECLINE 2
#define RESPONSE_CANCEL  3

#define PING_MODEL_PATH  "models/expert_zone/pingtool/pingtool.mdl"
#define PING_SOUND_PATH  "expert_zone/pingtool/click.wav"

// engine flags used to pick paintable entities (const.h)
#define PAINT_EF_NODRAW          0x020
#define PAINT_FSOLID_NOT_SOLID   0x0004
#define PAINT_FSOLID_TRIGGER     0x0008
#define PAINT_SOLID_NONE         0

// non-solid static props (see LoadNonSolidStaticProps)
#define NS_MAX_PROPS             4096
#define NS_MAX_MODEL_TRIS        32768   // models above this are skipped
#define NS_MAX_TOTAL_TRIS        400000  // all models of a map together
#define NS_TRI_BLOCK             12      // v0, v1, v2, normal (model space)
#define NS_MAX_MODEL_INDEX       8192
#define NS_ENT_BLOCK             19      // entity, model, origin[3], axes[9], scale, center[3], radius

/* Colour name, file name */
char gS_PaintColors[][][64] =    // Modify this to add/change colours
    {
        {"ColorRandom",     "random"         },
        { "ColorWhite",     "paint_white"    },
        { "ColorBlack",     "paint_black"    },
        { "ColorBlue",      "paint_blue"     },
        { "ColorLightBlue", "paint_lightblue"},
        { "ColorBrown",     "paint_brown"    },
        { "ColorCyan",      "paint_cyan"     },
        { "ColorGreen",     "paint_green"    },
        { "ColorDarkGreen", "paint_darkgreen"},
        { "ColorRed",       "paint_red"      },
        { "ColorOrange",    "paint_orange"   },
        { "ColorYellow",    "paint_yellow"   },
        { "ColorPink",      "paint_pink"     },
        { "ColorLightPink", "paint_lightpink"},
        { "ColorPurple",    "paint_purple"   },
};

char gS_PingColors[][][64] = {
    {"ColorTurquoise", "134;226;213;150"},
    { "ColorWhite",    "255;255;255;150"},
    { "ColorBlue",     "40;120;255;150" },
    { "ColorGreen",    "0;230;64;150"   },
    { "ColorRed",      "255;60;60;150"  },
    { "ColorOrange",   "255;125;35;150" },
    { "ColorYellow",   "255;235;0;150"  },
    { "ColorPink",     "255;192;203;150"},
    { "ColorPurple",   "168;70;228;150" },
    { "ColorCyan",     "0;255;255;150"  },
};

/* Size name, size suffix */
char gS_PaintSizes[][][64] =    // Modify this to add more sizes
    {
        {"PaintSizeSmall",   ""      },
        { "PaintSizeMedium", "_med"  },
        { "PaintSizeLarge",  "_large"},
};

int           gI_Sprites[sizeof(gS_PaintColors) - 1][sizeof(gS_PaintSizes)];
int           gI_Eraser[sizeof(gS_PaintSizes)];
int           gI_LastOpenedMenu[MAXPLAYERS + 1];

// Player Paint info
bool          gB_ErasePaint[MAXPLAYERS + 1];
bool          gB_IsPainting[MAXPLAYERS + 1];
float         gF_LastPaint[MAXPLAYERS + 1][3];

// Player Ping info
int           gI_PingEntity[2048] = { -1, ... };
int           gI_PlayerPing[MAXPLAYERS + 1];
int           gI_PlayerLastPing[MAXPLAYERS + 1];
Handle        gH_PingTimer[MAXPLAYERS + 1];

// Player Partner info
int           gI_Partner[MAXPLAYERS + 1];
int           gI_Partnering[MAXPLAYERS + 1];

// Player Partner Setting
bool          gB_ReciveRequest[MAXPLAYERS + 1];

// Paint Settings
int           gI_PlayerPaintColor[MAXPLAYERS + 1];
int           gI_PlayerPaintSize[MAXPLAYERS + 1];
bool          gB_PaintToAll[MAXPLAYERS + 1];
bool          gB_PaintMode[MAXPLAYERS + 1];

// Ping Settings
int           gI_PingColor[MAXPLAYERS + 1];
bool          gB_PingSound[MAXPLAYERS + 1];
bool          gB_PingDuration[MAXPLAYERS + 1];    // True - Until next ping 		False - Only few seconds
bool          gB_PingToAll[MAXPLAYERS + 1];

// Global Variables
int           gI_Tickrate;
int           gI_PingIntervalTick;
bool          gB_Late = false;
chatstrings_t gS_ChatStrings;
EngineVersion gEV_Type = Engine_Unknown;
int           gI_TELimitData;
Address       TELimitAddress;
bool          gB_Linux;

/* COOKIES */
Cookie        gH_PlayerPaintColor;
Cookie        gH_PlayerPaintSize;
Cookie        gH_PlayerReciveRequest;
Cookie        gH_PlayerPaintMode;

Cookie        gH_PlayerPingDuration;
Cookie        gH_PlayerPingSound;
Cookie        gH_PlayerPingColor;

/* CONVARS */
Convar        gCV_AccessFlag;
Convar        gCV_PingDuration;
Convar        gCV_PingInterval;
Convar        gCV_PaintSaveLoadCooldown;
Convar        gCV_PaintNonSolid;

/* DATABASE & SAVE */
float         g_fLastSaveLoad[MAXPLAYERS + 1];
Database      gH_SQL;
int           gI_Driver;
char          gS_MySQLPrefix[32];
ArrayList     g_hPaintData[MAXPLAYERS + 1];
ArrayList     g_hPendingPaints[MAXPLAYERS + 1];
int           g_iPaintLoadOffset[MAXPLAYERS + 1];
int           g_iConfirmAction[MAXPLAYERS + 1];

int           gI_NSPropCount;
int           gI_NSPropIndex[NS_MAX_PROPS];      // static prop index (decal hitbox = index + 1)
int           gI_NSPropModel[NS_MAX_PROPS];      // index into g_hNSModelTris / g_hNSModelBounds, -1 not loaded yet, -2 unusable
int           gI_NSPropDict[NS_MAX_PROPS];       // static prop dictionary entry
float         gF_NSPropOrigin[NS_MAX_PROPS][3];
float         gF_NSPropAxes[NS_MAX_PROPS][9];    // forward, left, up
float         gF_NSPropCenter[NS_MAX_PROPS][3];  // bounding sphere
float         gF_NSPropRadius[NS_MAX_PROPS];
ArrayList     g_hNSModelTris;                    // per model: ArrayList of triangles, or 0
ArrayList     g_hNSModelBounds;                  // per model: mins[3], maxs[3]
int           gI_NSTriCount;
ArrayList     g_hNSDictModel;                    // per dictionary entry: model index, -1 not loaded yet, -2 unusable
ArrayList     g_hNSDictName;                     // per dictionary entry: model path
StringMap     g_hNSEntModels;                    // entity model path -> model index, < 0 unusable
int           gI_NSEntModelByIndex[NS_MAX_MODEL_INDEX]; // per model precache index: model index + 3, 0 not checked yet
ArrayList     g_hNSModelEnts;                    // ModelEntities(): NS_ENT_BLOCK per entity
int           gI_NSModelEntsTick = -1;

enum struct PaintData
{
    float x;
    float y;
    float z;
    int   color;
    int   size;
}

public Plugin myinfo =
{
    name        = "[shavit-surf] Mark",
    author      = "SlidyBat, Ciallo-Ani, KikI, Nora",
    description = "Allow players to mark a position with decals or ping markers.",
    version     = "4.0",
    url         = "https://github.com/bhopppp/Shavit-Surf-Timer"


}

public void
    OnPluginStart()
{
    /* Register Cookies */
    gH_PlayerPaintColor       = new Cookie("mark_playerpaintcolor", "mark_playerpaintcolor", CookieAccess_Protected);
    gH_PlayerPaintSize        = new Cookie("mark_playerpaintsize", "mark_playerpaintsize", CookieAccess_Protected);
    gH_PlayerPaintMode        = new Cookie("mark_playerpaintmode", "mark_playerpaintmode", CookieAccess_Protected);
    gH_PlayerReciveRequest    = new Cookie("mark_playerreciverequest", "mark_playerreciverequest", CookieAccess_Protected);

    gH_PlayerPingDuration     = new Cookie("paint_playerpingduration", "paint_playerpingduration", CookieAccess_Protected);
    gH_PlayerPingSound        = new Cookie("paint_playerpingsound", "paint_playerpingsound", CookieAccess_Protected);
    gH_PlayerPingColor        = new Cookie("paint_playerpingcolor", "paint_playerpingcolor", CookieAccess_Protected);

    gCV_AccessFlag            = new Convar("shavit_mark_displaytoall_accessflag", "", "Admin flag to require privileges for send decals or ping markers to all players", 0, false, 0.0, false, 0.0);
    gCV_PingDuration          = new Convar("shavit_mark_pingduration", "4.0", "The duration time (in seconds) of ping marks\n 0.0 - Until next ping marks created", 0, true, 0.0, true, 20.0);
    gCV_PingInterval          = new Convar("shavit_mark_pinginterval", "0.5", "The minimum time interval (in seconds) between two ping marks", 0, true, 0.1, true, 5.0);
    gCV_PaintSaveLoadCooldown = new Convar("shavit_mark_save_load_cooldown", "5.0", "Cooldown in seconds for saving/loading paints.", 0, true, 0.0);
    gCV_PaintNonSolid         = new Convar("shavit_mark_paint_nonsolid", "1", "Allow painting on non-solid entities, static props and world surfaces without collision", 0, true, 0.0, true, 1.0);
    Convar.AutoExecConfig();

    gCV_PingInterval.AddChangeHook(OnConVarChanged);

    gI_Tickrate = RoundToNearest(1.0 / GetTickInterval());

    LoadDHooks();

    /* COMMANDS */
    RegConsoleCmd("+paint", Command_EnablePaint, "Start Painting");
    RegConsoleCmd("-paint", Command_DisablePaint, "Stop Painting");
    RegConsoleCmd("sm_paint", Command_Paint, "Open a paint menu for a client");
    RegConsoleCmd("sm_paintcolour", Command_PaintColour, "Open a paint color menu for a client");
    RegConsoleCmd("sm_paintcolor", Command_PaintColour, "Open a paint color menu for a client");
    RegConsoleCmd("sm_paintsize", Command_PaintSize, "Open a paint size menu for a client");
    RegConsoleCmd("sm_paintmode", Command_PaintMode, "Toggle paint mode for a client");
    RegConsoleCmd("sm_painteraser", Command_PaintErase, "Toggle paint eraser for a client");

    RegConsoleCmd("sm_ping", Command_Ping, "Ping the position where player aiming at");
    RegConsoleCmd("sm_pingmenu", Command_PingMenu, "Open a ping menu for a client");
    RegConsoleCmd("sm_pingcolor", Command_PingColor, "Open a ping color menu for a client");

    RegConsoleCmd("sm_paintsave", Command_PaintSave, "Save your current paints");
    RegConsoleCmd("sm_paintload", Command_PaintLoad, "Load your saved paints");
    RegConsoleCmd("sm_paintdelete", Command_PaintDelete, "Delete your saved paints");
    RegConsoleCmd("sm_savepaint", Command_PaintSave, "Save your current paints");
    RegConsoleCmd("sm_loadpaint", Command_PaintLoad, "Load your saved paints");
    RegConsoleCmd("sm_deletepaint", Command_PaintDelete, "Delete your saved paints");

    LoadTranslations("shavit-common.phrases");
    LoadTranslations("shavit-mark.phrases");

    /* Late loading */
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i))
        {
            OnClientCookiesCached(i);
        }
    }

    if (gB_Late || LibraryExists("shavit"))
    {
        Shavit_OnChatConfigLoaded();
        Shavit_OnDatabaseLoaded();
    }
}

void LoadDHooks()
{
    GameData gamedata = new GameData("shavit.games");

    if (gamedata == null)
    {
        SetFailState("Failed to load shavit gamedata");
    }

    gB_Linux = (gamedata.GetOffset("OS") == 2);

    gEV_Type = GetEngineVersion();

    if (gEV_Type == Engine_CSS)
    {
        // TELimit
        TELimitAddress = GameConfGetAddress(gamedata, "TELimit");

        if (TELimitAddress == Address_Null)
        {
            SetFailState("Failed to get address for TELimit");
        }

        gI_TELimitData = LoadFromAddress(TELimitAddress, NumberType_Int8);

        if (gB_Linux)
        {
            StoreToAddress(TELimitAddress, 0x02, NumberType_Int8);
        }
        else
        {
            StoreToAddress(TELimitAddress, 0xFF, NumberType_Int8);
        }
    }

    delete gamedata;
}

public void OnPluginEnd()
{
    if (TELimitAddress == Address_Null)
    {
        return;
    }

    StoreToAddress(TELimitAddress, gI_TELimitData, NumberType_Int8);
}

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    gB_Late = late;

    return APLRes_Success;
}

public void OnClientCookiesCached(int client)
{
    if (!GetClientCookieInt(client, gH_PlayerPaintColor, gI_PlayerPaintColor[client]))
    {
        SetClientCookieInt(client, gH_PlayerPaintColor, 4);
    }

    if (!GetClientCookieInt(client, gH_PlayerPaintSize, gI_PlayerPaintSize[client]))
    {
        SetClientCookieInt(client, gH_PlayerPaintSize, 0);
    }

    if (!GetClientCookieBool(client, gH_PlayerPaintMode, gB_PaintMode[client]))
    {
        SetClientCookieBool(client, gH_PlayerPaintMode, false);
    }

    if (!GetClientCookieBool(client, gH_PlayerPingSound, gB_PingSound[client]))
    {
        gB_PingSound[client] = true;
        SetClientCookieBool(client, gH_PlayerPingSound, true);
    }

    if (!GetClientCookieBool(client, gH_PlayerPingDuration, gB_PingDuration[client]))
    {
        SetClientCookieBool(client, gH_PlayerPingDuration, false);
    }

    if (!GetClientCookieInt(client, gH_PlayerPingColor, gI_PingColor[client]))
    {
        gI_PingColor[client] = 0;
        SetClientCookieInt(client, gH_PlayerPingColor, 0);
    }

    if (!GetClientCookieBool(client, gH_PlayerReciveRequest, gB_ReciveRequest[client]))
    {
        gB_ReciveRequest[client] = true;
        SetClientCookieBool(client, gH_PlayerReciveRequest, true);
    }

    gB_PingToAll[client]  = false;
    gB_PaintToAll[client] = false;

    gI_Partner[client]    = 0;
}

public void OnConfigsExecuted()
{
    gI_PingIntervalTick = RoundToCeil(gCV_PingInterval.FloatValue * float(gI_Tickrate));
}

public void OnConVarChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    if (StrEqual(oldValue, newValue))
    {
        return;
    }

    if (convar == gCV_PingInterval)
    {
        gI_PingIntervalTick = RoundToCeil(gCV_PingInterval.FloatValue * float(gI_Tickrate));
    }
}

public void OnMapStart()
{
    // Clear paint data for all clients on map change
    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_hPaintData[i] != null)
        {
            g_hPaintData[i].Clear();
        }
    }

    char buffer[PLATFORM_MAX_PATH];

    for (int color = 1; color < sizeof(gS_PaintColors); color++)
    {
        for (int size = 0; size < sizeof(gS_PaintSizes); size++)
        {
            Format(buffer, sizeof(buffer), "decals/paint/%s%s.vmt", gS_PaintColors[color][1], gS_PaintSizes[size][1]);
            gI_Sprites[color - 1][size] = PrecachePaint(buffer);    // color - 1 because starts from [1], [0] is reserved for random
        }
    }

    for (int size = 0; size < sizeof(gS_PaintSizes); size++)
    {
        Format(buffer, sizeof(buffer), "decals/paint/paint_eraser%s.vmt", gS_PaintSizes[size][1]);
        gI_Eraser[size] = PrecachePaint(buffer);
    }

    AddFilesToDownloadsTable();

    // last, so the paint materials are always precached
    LoadMapSurfaces();
}

public void OnClientConnected(int client)
{
    gI_PlayerPing[client]                = 0;
    gI_PingEntity[gI_PlayerPing[client]] = -1;
    gI_PlayerLastPing[client]            = 0;

    g_fLastSaveLoad[client]              = 0.0;

    delete g_hPaintData[client];
    g_hPaintData[client] = new ArrayList(sizeof(PaintData));

    delete g_hPendingPaints[client];
    g_hPendingPaints[client]   = null;
    g_iPaintLoadOffset[client] = 0;
}

public void OnMapEnd()
{
    for (int i = 0; i++; i <= MaxClients)
    {
        RemovePing(i);
    }
}

public void Shavit_OnChatConfigLoaded()
{
    Shavit_GetChatStringsStruct(gS_ChatStrings);
}

public Action Command_EnablePaint(int client, int args)
{
    gB_IsPainting[client] = true;

    return Plugin_Handled;
}

public Action Command_DisablePaint(int client, int args)
{
    if (!gB_PaintMode[client])
    {
        gB_IsPainting[client] = false;
    }

    return Plugin_Handled;
}

public Action Command_Paint(int client, int args)
{
    OpenPaintMenu(client);

    return Plugin_Handled;
}

public Action Command_PingMenu(int client, int args)
{
    OpenPingMenu(client);

    return Plugin_Handled;
}

public Action Command_Ping(int client, int args)
{
    if (!IsValidClient(client))
    {
        return Plugin_Handled;
    }

    if (GetGameTickCount() - gI_PlayerLastPing[client] <= gI_PingIntervalTick)
    {
        return Plugin_Handled;
    }

    RemovePing(client);

    float pos[3];
    if (!TraceEye(client, pos))
    {
        return Plugin_Handled;
    }

    float angle[3];
    CaculatePlaneRotation(angle);

    float vec[3];
    GetAngleVectors(angle, vec, NULL_VECTOR, NULL_VECTOR);

    pos[0] -= vec[0] * 1.0;
    pos[1] -= vec[1] * 1.0;
    pos[2] -= vec[2] * 1.0;

    int color[4];
    GetPingColor(gI_PingColor[client], color);

    CreatePingEffect(client, pos, angle, color, gCV_PingDuration.FloatValue);

    return Plugin_Handled;
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon, int &subtype, int &cmdnum, int &tickcount, int &seed, int mouse[2])
{
    if (cmdnum % 2 != 0)
    {
        return Plugin_Continue;
    }

    if (IsClientInGame(client) && gB_IsPainting[client])
    {
        // Detect start of new stroke to allow first paint immediately
        static bool bWasPainting[MAXPLAYERS + 1];
        if (!bWasPainting[client])
        {
            gF_LastPaint[client][0] = -99999.0;
            bWasPainting[client]    = true;
        }

        static float pos[3];
        TracePaint(client, pos);

        // Dynamic spacing to prevent excessive stacking of large paints
        // Squared distances: Small(5^2=25), Medium(15^2=225), Large(40^2=1600)
        static float minSpacingSq[] = { 25.0, 225.0, 1600.0 };
        int          sizeIdx        = gI_PlayerPaintSize[client];
        if (sizeIdx < 0 || sizeIdx >= sizeof(minSpacingSq)) sizeIdx = 0;

        if (GetVectorDistance(pos, gF_LastPaint[client], true) > minSpacingSq[sizeIdx])
        {
            if (gB_ErasePaint[client])
            {
                EracePaint(client, pos, gI_PlayerPaintSize[client]);
            }
            else
            {
                AddPaint(client, pos, gI_PlayerPaintColor[client], sizeIdx);
            }

            gF_LastPaint[client] = pos;
        }

        if (gB_PaintMode[client])
        {
            gB_IsPainting[client] = false;
            bWasPainting[client]  = false;
        }
    }
    else
    {
        static bool bWasPainting[MAXPLAYERS + 1];
        bWasPainting[client] = false;
    }

    return Plugin_Continue;
}

void OpenPingMenu(int client)
{
    gI_LastOpenedMenu[client] = MENU_PING;

    Menu menu                 = new Menu(Ping_MenuHandler);

    menu.SetTitle("%T\n  \n%T\n ", "PingMenuTitle", client, "PingTips", client);

    char sMenuItem[64];

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T", "CreatePingMarker", client);
    menu.AddItem("ping", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T\n ", "RemovePingMarker", client);
    menu.AddItem("unping", sMenuItem);

    if (gI_Partner[client] == 0)
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%T\n ", "PaintSelectPartner", client);
        menu.AddItem("partner", sMenuItem);
    }
    else
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%T: %N\n ", "RemovePartner", client, gI_Partner[client]);
        menu.AddItem("remove", sMenuItem);
    }

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T\n \n \n \n ", "PingOptions", client);
    menu.AddItem("option", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "<< %T", "PaintMenuTitle", client);
    menu.AddItem("paintmenu", sMenuItem);

    menu.Display(client, MENU_TIME_FOREVER);
}

public int Ping_MenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        char sInfo[16];
        menu.GetItem(param2, sInfo, sizeof(sInfo));

        if (StrEqual(sInfo, "ping"))
        {
            Command_Ping(param1, 0);
            OpenPingMenu(param1);
        }
        else if (StrEqual(sInfo, "unping"))
        {
            RemovePing(param1);

            OpenPingMenu(param1);
        }
        else if (StrEqual(sInfo, "option"))
        {
            OpenPingOptionMenu(param1);
        }
        else if (StrEqual(sInfo, "partner"))
        {
            OpenPartnerMenu(param1);
        }
        else if (StrEqual(sInfo, "remove"))
        {
            RemovePartner(param1);

            OpenPingMenu(param1);
        }
        else if (StrEqual(sInfo, "paintmenu"))
        {
            OpenPaintMenu(param1);
        }
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }

    return 0;
}

public void OpenPingOptionMenu(int client)
{
    Menu menu = new Menu(PingtOption_MenuHandler);
    menu.SetTitle("%T\n ", "PingOptionMenuTitle", client);

    char sMenuItem[64];
    FormatEx(sMenuItem, sizeof(sMenuItem), "%T: ", "PingDuration", client);

    if (gB_PingDuration[client])
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%s%T", sMenuItem, "DurationLong", client);
    }
    else
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%s%T", sMenuItem, "DurationShort", client, gCV_PingDuration.IntValue);
    }

    menu.AddItem("duration", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T: %T", "PingColor", client, gS_PingColors[gI_PingColor[client]][0], client);
    menu.AddItem("color", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "[%T] %T", gB_PingSound[client] ? "ItemEnabled" : "ItemDisabled", client, "PingSound", client);
    menu.AddItem("sound", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "[%T] %T", gB_ReciveRequest[client] ? "ItemEnabled" : "ItemDisabled", client, "ReceivePartnerRequest", client);
    menu.AddItem("receive", sMenuItem);

    if (CheckClientAccess(client))
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%T: %T", "PingObject", client, gB_PingToAll[client] ? "ObjectAll" : "ObjectSingle", client);
        menu.AddItem("object", sMenuItem);
    }

    menu.ExitBackButton = true;

    menu.Display(client, MENU_TIME_FOREVER);
}

public int PingtOption_MenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        char sInfo[16];
        menu.GetItem(param2, sInfo, sizeof(sInfo));

        if (StrEqual(sInfo, "duration"))
        {
            gB_PingDuration[param1] = !gB_PingDuration[param1];
            SetClientCookieBool(param1, gH_PlayerPingDuration, gB_PingDuration[param1]);

            OpenPingOptionMenu(param1);
        }
        else if (StrEqual(sInfo, "color"))
        {
            OpenPingColorMenu(param1);
        }
        else if (StrEqual(sInfo, "sound"))
        {
            gB_PingSound[param1] = !gB_PingSound[param1];
            SetClientCookieBool(param1, gH_PlayerPingSound, gB_PingSound[param1]);

            OpenPingOptionMenu(param1);
        }
        else if (StrEqual(sInfo, "receive"))
        {
            gB_ReciveRequest[param1] = !gB_ReciveRequest[param1];

            SetClientCookieBool(param1, gH_PlayerReciveRequest, gB_ReciveRequest[param1]);
            OpenPingOptionMenu(param1);
        }
        else if (StrEqual(sInfo, "object"))
        {
            gB_PingToAll[param1] = !gB_PingToAll[param1];
            OpenPingOptionMenu(param1);
        }
    }
    else if (action == MenuAction_Cancel)
    {
        OpenPingMenu(param1);
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }

    return 0;
}

public Action Command_PingColor(int client, int args)
{
    OpenPingColorMenu(client);

    return Plugin_Continue;
}

void OpenPingColorMenu(int client, int item = 0)
{
    Menu menu = new Menu(PingColour_MenuHandler);

    menu.SetTitle("%T\n ", "PingColorMenuTitle", client);

    char sMenuItem[64];
    for (int i = 0; i < sizeof(gS_PingColors); i++)
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%T", gS_PingColors[i][0], client);

        menu.AddItem("", sMenuItem, gI_PingColor[client] == i ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
    }

    menu.ExitBackButton = true;
    menu.DisplayAt(client, item, MENU_TIME_FOREVER);
}

public int PingColour_MenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        gI_PingColor[param1] = param2;
        SetClientCookieInt(param1, gH_PlayerPingColor, gI_PingColor[param1]);

        if (gI_PlayerPing[param1] > 0)
        {
            int color[4];
            GetPingColor(param2, color);
            SetEntityRenderColor(gI_PlayerPing[param1], color[0], color[1], color[2], color[3]);
        }

        OpenPingColorMenu(param1, GetMenuSelectionPosition());
    }
    else if (action == MenuAction_Cancel)
    {
        OpenPingOptionMenu(param1);
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }

    return 0;
}

void OpenPaintMenu(int client)
{
    gI_LastOpenedMenu[client] = MENU_PAINT;

    Menu menu                 = new Menu(Paint_MenuHandler);

    menu.SetTitle("%T\n  \n%T\n ", "PaintMenuTitle", client, "PaintTips", client);

    char sMenuItem[64];

    if (gB_PaintMode[client])
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%T\n ", gB_ErasePaint[client] ? "ToggleErase" : "TogglePaint", client);
        menu.AddItem("paint", sMenuItem);
    }
    else
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "[%T] %T\n ", gB_IsPainting[client] ? "ItemEnabled" : "ItemDisabled", client, gB_ErasePaint[client] ? "ToggleErase" : "TogglePaint", client);
        menu.AddItem("paint", sMenuItem);
    }

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T: %T", "PaintEraser", client, gB_ErasePaint[client] ? "EraserOn" : "EraserOff", client);
    menu.AddItem("erase", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T\n ", "PaintClear", client);
    menu.AddItem("clear", sMenuItem);

    if (gI_Partner[client] == 0)
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%T\n ", "PaintSelectPartner", client);
        menu.AddItem("partner", sMenuItem);
    }
    else
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%T: %N\n ", "RemovePartner", client, gI_Partner[client]);
        menu.AddItem("remove", sMenuItem);
    }

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T\n \n ", "PaintOptions", client);
    menu.AddItem("option", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T", "PaintSave", client);
    menu.AddItem("save", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T\n ", "PaintLoad", client);
    menu.AddItem("load", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T\n ", "PaintDelete", client);
    menu.AddItem("delete", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T >>", "PingMenuTitle", client);
    menu.AddItem("pingmenu", sMenuItem);

    menu.Display(client, MENU_TIME_FOREVER);
}

public int Paint_MenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        char sInfo[16];
        menu.GetItem(param2, sInfo, sizeof(sInfo));

        if (StrEqual(sInfo, "paint"))
        {
            gB_IsPainting[param1] = !gB_IsPainting[param1];
            OpenPaintMenu(param1);
        }
        else if (StrEqual(sInfo, "option"))
        {
            OpenPaintOptionMenu(param1);
        }
        else if (StrEqual(sInfo, "erase"))
        {
            gB_ErasePaint[param1] = !gB_ErasePaint[param1];
            OpenPaintMenu(param1);
        }
        else if (StrEqual(sInfo, "clear"))
        {
            OpenConfirmMenu(param1, 0);
        }
        else if (StrEqual(sInfo, "partner"))
        {
            OpenPartnerMenu(param1);
        }
        else if (StrEqual(sInfo, "remove"))
        {
            RemovePartner(param1);

            OpenPaintMenu(param1);
        }
        else if (StrEqual(sInfo, "save"))
        {
            Command_PaintSave(param1, 0);
            OpenPaintMenu(param1);
        }
        else if (StrEqual(sInfo, "load"))
        {
            Command_PaintLoad(param1, 0);
            OpenPaintMenu(param1);
        }
        else if (StrEqual(sInfo, "delete"))
        {
            OpenConfirmMenu(param1, 1);
        }
        else if (StrEqual(sInfo, "pingmenu"))
        {
            OpenPingMenu(param1);
        }
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }

    return 0;
}

void OpenPaintOptionMenu(int client)
{
    Menu menu = new Menu(PaintOption_MenuHandler);
    menu.SetTitle("%T\n ", "PaintOptionMenuTitle", client);

    char sMenuItem[64];
    FormatEx(sMenuItem, sizeof(sMenuItem), "%T: %T", "PaintMode", client, gB_PaintMode[client] ? "ModeSingle" : "ModeContinuous", client);
    menu.AddItem("mode", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T: %T", "PaintColor", client, gS_PaintColors[gI_PlayerPaintColor[client]][0], client);
    menu.AddItem("color", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T: %T", "PaintSize", client, gS_PaintSizes[gI_PlayerPaintSize[client]][0], client);
    menu.AddItem("size", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "[%T] %T", gB_ReciveRequest[client] ? "ItemEnabled" : "ItemDisabled", client, "ReceivePartnerRequest", client);
    menu.AddItem("receive", sMenuItem);

    if (CheckClientAccess(client))
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%T: %T", "PaintObject", client, gB_PaintToAll[client] ? "ObjectAll" : "ObjectSingle", client);
        menu.AddItem("object", sMenuItem);
    }

    menu.ExitBackButton = true;

    menu.Display(client, MENU_TIME_FOREVER);
}

public int PaintOption_MenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        char sInfo[16];
        menu.GetItem(param2, sInfo, sizeof(sInfo));

        if (StrEqual(sInfo, "color"))
        {
            OpenPaintColorMenu(param1);
        }
        else if (StrEqual(sInfo, "size"))
        {
            OpenPaintSizeMenu(param1);
        }
        else if (StrEqual(sInfo, "mode"))
        {
            if (gB_IsPainting[param1])
            {
                Shavit_PrintToChat(param1, "%T", "PaintModeChangeError", param1);
            }
            else
            {
                gB_PaintMode[param1] = !gB_PaintMode[param1];
                SetClientCookieBool(param1, gH_PlayerPaintMode, gB_PaintMode[param1]);
            }

            OpenPaintOptionMenu(param1);
        }
        else if (StrEqual(sInfo, "object"))
        {
            gB_PaintToAll[param1] = !gB_PaintToAll[param1];

            OpenPaintOptionMenu(param1);
        }
        else if (StrEqual(sInfo, "receive"))
        {
            gB_ReciveRequest[param1] = !gB_ReciveRequest[param1];
            SetClientCookieBool(param1, gH_PlayerReciveRequest, gB_ReciveRequest[param1]);

            OpenPaintOptionMenu(param1);
        }
    }
    else if (action == MenuAction_Cancel)
    {
        OpenPaintMenu(param1);
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }

    return 0;
}

public Action Command_PaintColour(int client, int args)
{
    OpenPaintColorMenu(client);

    return Plugin_Continue;
}

void OpenPaintColorMenu(int client, int item = 0)
{
    Menu menu = new Menu(PaintColour_MenuHandler);

    menu.SetTitle("%T\n ", "PaintColorMenuTitle", client);

    char sMenuItem[64];
    for (int i = 0; i < sizeof(gS_PaintColors); i++)
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%T", gS_PaintColors[i][0], client);

        menu.AddItem("", sMenuItem, gI_PlayerPaintColor[client] == i ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
    }

    menu.ExitBackButton = true;
    menu.DisplayAt(client, item, MENU_TIME_FOREVER);
}

public int PaintColour_MenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        gI_PlayerPaintColor[param1] = param2;
        SetClientCookieInt(param1, gH_PlayerPaintColor, gI_PlayerPaintColor[param1]);

        OpenPaintColorMenu(param1, GetMenuSelectionPosition());
    }
    else if (action == MenuAction_Cancel)
    {
        OpenPaintOptionMenu(param1);
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }

    return 0;
}

public void RemovePartner(int client)
{
    if (gI_Partner[client] != 0)
    {
        int partner         = gI_Partner[client];

        gI_Partner[client]  = 0;
        gI_Partner[partner] = 0;

        char sName[64];
        GetClientName(client, sName, sizeof(sName));
        char sPartnerName[64];
        GetClientName(partner, sPartnerName, sizeof(sPartnerName));

        Shavit_PrintToChat(client, "%T", "Unpartnered", client, gS_ChatStrings.sVariable2, sPartnerName, gS_ChatStrings.sText);
        Shavit_PrintToChat(partner, "%T", "Unpartnered", partner, gS_ChatStrings.sVariable2, sName, gS_ChatStrings.sText);
    }
    else
    {
        Shavit_PrintToChat(client, "%T", "NoPartner", client);
    }
}

public void OnClientDisconnect(int client)
{
    if (gI_Partnering[client] != 0)
    {
        PartneringResponse(client, gI_Partnering[client], 4);
    }

    if (gI_Partner[client] != 0)
    {
        char sName[64];
        GetClientName(client, sName, sizeof(sName));
        Shavit_PrintToChat(gI_Partner[client], "%T", "PartnerDisconnected", gI_Partner[client], gS_ChatStrings.sVariable2, sName, gS_ChatStrings.sText);
        gI_Partner[gI_Partner[client]] = 0;
        gI_Partner[client]             = 0;
    }

    RemovePing(client);

    delete g_hPaintData[client];
    delete g_hPendingPaints[client];
}

public void OpenPartnerMenu(int client)
{
    Menu menu = new Menu(Partner_MenuHandler);
    menu.SetTitle("%T\n ", "SendPartnerRequest", client);

    char sMenuItem[64];
    char sInfo[8];

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T\n ", "Refresh", client);
    menu.AddItem("refresh", sMenuItem);

    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && !IsFakeClient(i) && i != client && gB_ReciveRequest[i] && gI_Partner[i] == 0 && gI_Partnering[i] == 0)
        {
            IntToString(i, sInfo, sizeof(sInfo));
            FormatEx(sMenuItem, sizeof(sMenuItem), "%N", i);
            menu.AddItem(sInfo, sMenuItem);
        }
    }

    if (menu.ItemCount == 1)
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%T", "NoPartnerFound", client);
        menu.AddItem("", sMenuItem, ITEMDRAW_DISABLED);
    }

    menu.ExitBackButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
}

public int Partner_MenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        char sInfo[8];
        menu.GetItem(param2, sInfo, sizeof(sInfo));

        if (StrEqual(sInfo, "refresh"))
        {
            OpenPartnerMenu(param1);
        }
        else
        {
            int partner = StringToInt(sInfo);

            SendPartnerRequest(param1, partner);
            Shavit_PrintToChat(param1, "%T", "RequestSent", param1);
        }
    }
    else if (action == MenuAction_Cancel)
    {
        if (gI_LastOpenedMenu[param1] == MENU_PAINT)
        {
            OpenPaintMenu(param1);
        }
        else if (gI_LastOpenedMenu[param1] == MENU_PING)
        {
            OpenPingMenu(param1);
        }
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }

    return 0;
}

public void SendPartnerRequest(int client, int partner)
{
    gI_Partnering[client]  = partner;
    gI_Partnering[partner] = client;

    char sName[64];
    GetClientName(client, sName, sizeof(sName));
    char sPartnerName[64];
    GetClientName(partner, sPartnerName, sizeof(sPartnerName));

    char sMenuItem[64];
    char sInfo[8];
    Menu waitingResponseMenu = new Menu(PartnerWaitingResponse_MenuHandler);
    waitingResponseMenu.SetTitle("%T\n ", "ResponseWaitingMenuTitle", client, sPartnerName);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T", "CancelRequest", client);
    IntToString(partner, sInfo, sizeof(sInfo));
    waitingResponseMenu.AddItem(sInfo, sMenuItem);

    waitingResponseMenu.ExitButton = false;
    waitingResponseMenu.Display(client, MENU_TIME_FOREVER);

    Menu requestMenu = new Menu(PartnerRequest_MenuHandler);
    requestMenu.SetTitle("%T\n ", "ReceivedRequest", partner, sName);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T", "AcceptRequest", partner);
    FormatEx(sInfo, sizeof(sInfo), "a;%d", client);
    requestMenu.AddItem(sInfo, sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T", "DeclineRequest", partner);
    FormatEx(sInfo, sizeof(sInfo), "d;%d", client);
    requestMenu.AddItem(sInfo, sMenuItem);

    requestMenu.ExitButton = false;
    requestMenu.Display(partner, MENU_TIME_FOREVER);
}

public int PartnerWaitingResponse_MenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        char sInfo[8];
        menu.GetItem(param2, sInfo, sizeof(sInfo));

        int partner = StringToInt(sInfo);

        PartneringResponse(param1, partner, RESPONSE_CANCEL);
    }
    else if (action == MenuAction_Cancel)
    {
        char sInfo[8];
        menu.GetItem(0, sInfo, sizeof(sInfo));
        int partner = StringToInt(sInfo);

        PartneringResponse(param1, partner, RESPONSE_CANCEL);
    }

    return 0;
}

public int PartnerRequest_MenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        char sInfo[16];
        menu.GetItem(param2, sInfo, sizeof(sInfo));

        char sExploded[2][8];
        ExplodeString(sInfo, ";", sExploded, 2, 8);

        int partner = StringToInt(sExploded[1]);

        if (StrEqual(sExploded[0], "a"))
        {
            PartneringResponse(param1, partner, RESPONSE_ACCEPT);
        }
        else if (StrEqual(sExploded[0], "d"))
        {
            PartneringResponse(param1, partner, RESPONSE_DECLINE);
        }
    }
    else if (action == MenuAction_Cancel)
    {
        char sInfo[16];
        menu.GetItem(0, sInfo, sizeof(sInfo));

        char sExploded[2][8];
        ExplodeString(sInfo, ";", sExploded, 2, 8);

        int partner = StringToInt(sExploded[1]);

        PartneringResponse(param1, partner, RESPONSE_DECLINE);
    }

    return 0;
}

public void PartneringResponse(int client, int partner, int status)
{
    Menu menu           = new Menu(PartnerResponse_MenuHandler);
    menu.ExitBackButton = false;
    menu.ExitButton     = false;

    char sName[64];
    GetClientName(client, sName, sizeof(sName));
    char sPartnerName[64];
    GetClientName(partner, sPartnerName, sizeof(sPartnerName));

    if (status == RESPONSE_ACCEPT)    // accept
    {
        menu.SetTitle("%T\n%T\n ", "RequestAccepted", partner, sName, "MenuAutoClose", partner);

        gI_Partner[client]  = partner;
        gI_Partner[partner] = client;

        Shavit_PrintToChat(client, "%T", "Partnered", client, gS_ChatStrings.sVariable2, sPartnerName, gS_ChatStrings.sText);
        Shavit_PrintToChat(partner, "%T", "Partnered", partner, gS_ChatStrings.sVariable2, sName, gS_ChatStrings.sText);
    }
    else
    {
        if (status == RESPONSE_DECLINE)    // decline
        {
            menu.SetTitle("%T\n%T\n ", "RequestDeclined", partner, sName, "MenuAutoClose", partner);
        }
        else if (status == RESPONSE_CANCEL)    // cancel
        {
            menu.SetTitle("%T\n%T\n ", "RequestCanceled", partner, sName, "MenuAutoClose", partner);
        }
        else
        {
            menu.SetTitle("%T\n%T\n ", "RequestAborted", partner, sName, "MenuAutoClose", partner);
        }
    }

    char sMenuItem[64];
    FormatEx(sMenuItem, sizeof(sMenuItem), "%T", "MenuClose", partner);
    menu.AddItem("close", sMenuItem);

    menu.Display(partner, 10);

    gI_Partnering[client]  = 0;
    gI_Partnering[partner] = 0;
}

public int PartnerResponse_MenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        // nothing here
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }

    return 0;
}

public Action Command_PaintSize(int client, int args)
{
    OpenPaintSizeMenu(client);

    return Plugin_Continue;
}

public Action Command_PaintMode(int client, int args)
{
    if (gB_IsPainting[client])
    {
        Shavit_PrintToChat(client, "%T", "PaintModeChangeError", client);
    }
    else
    {
        gB_PaintMode[client] = !gB_PaintMode[client];

        char sValue[8];
        IntToString(view_as<int>(gB_PaintMode[client]), sValue, sizeof(sValue));
        gH_PlayerPaintMode.Set(client, sValue);

        Shavit_PrintToChat(client, "%T: %T", "PaintMode", client, gB_PaintMode[client] ? "ModeSingle" : "ModeContinuous", client);
    }

    return Plugin_Continue;
}

public Action Command_PaintErase(int client, int args)
{
    gB_ErasePaint[client] = !gB_ErasePaint[client];
    Shavit_PrintToChat(client, "%T: %T", "PaintEraser", client, gB_ErasePaint[client] ? "EraserOn" : "EraserOff", client);

    return Plugin_Continue;
}

void OpenPaintSizeMenu(int client, int item = 0)
{
    Menu menu = new Menu(PaintSize_MenuHandler);

    menu.SetTitle("%T\n ", "PaintSizeMenuTitle", client);

    char sMenuItem[64];
    for (int i = 0; i < sizeof(gS_PaintSizes); i++)
    {
        FormatEx(sMenuItem, sizeof(sMenuItem), "%T", gS_PaintSizes[i][0], client);
        menu.AddItem("", sMenuItem, gI_PlayerPaintSize[client] == i ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
    }

    menu.ExitBackButton = true;
    menu.DisplayAt(client, item, MENU_TIME_FOREVER);
}

public int PaintSize_MenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        gI_PlayerPaintSize[param1] = param2;
        SetClientCookieInt(param1, gH_PlayerPaintSize, gI_PlayerPaintSize[param1]);

        OpenPaintSizeMenu(param1, GetMenuSelectionPosition());
    }
    else if (action == MenuAction_Cancel)
    {
        OpenPaintOptionMenu(param1);
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }

    return 0;
}

public int CreatePingEffect(int client, float pos[3], float rotation[3], int color[4], float duration)
{
    int iEntity            = CreateEntityByName("prop_dynamic_override");

    gI_PlayerPing[client]  = iEntity;
    gI_PingEntity[iEntity] = client;

    SetEntityModel(iEntity, PING_MODEL_PATH);
    DispatchSpawn(iEntity);
    ActivateEntity(iEntity);
    SetEntPropVector(iEntity, Prop_Data, "m_angRotation", rotation);
    SetEntityRenderMode(iEntity, RENDER_TRANSALPHA);
    SetEntityRenderColor(iEntity, color[0], color[1], color[2], color[3]);
    SDKHook(iEntity, SDKHook_SetTransmit, Hook_SetPingTransmit);
    TeleportEntity(iEntity, pos, NULL_VECTOR, NULL_VECTOR);

    if (gB_PingSound[client])
    {
        EmitSoundToClient(client, PING_SOUND_PATH);
    }

    if (gI_Partner[client] > 0 && gB_PingSound[gI_Partner[client]])
    {
        EmitSoundToClient(gI_Partner[client], PING_SOUND_PATH);
    }

    gI_PlayerLastPing[client] = GetGameTickCount();

    if (!gB_PingDuration[client])
    {
        gH_PingTimer[client] = CreateTimer(duration, Timer_RemovePingEffect, iEntity, TIMER_FLAG_NO_MAPCHANGE);
    }

    return iEntity;
}

public Action Hook_SetPingTransmit(int entity, int other)
{
    int target = other;
    int owner  = gI_PingEntity[entity];

    if (IsClientObserver(other))
    {
        int iObserverMode = GetEntProp(other, Prop_Send, "m_iObserverMode");

        if (iObserverMode >= 3 && iObserverMode <= 7)
        {
            int iTarget = GetEntPropEnt(other, Prop_Send, "m_hObserverTarget");

            if (IsValidEntity(target))
            {
                target = iTarget;
            }
        }
    }

    if (owner > 0 && gB_PingToAll[owner])
    {
        return Plugin_Continue;
    }

    if (target == owner || target == gI_Partner[owner])
    {
        return Plugin_Continue;
    }

    return Plugin_Handled;
}

public Action Timer_RemovePingEffect(Handle timer, int entity)
{
    int client           = gI_PingEntity[entity];

    gH_PingTimer[client] = null;

    if (client == -1 || gI_PlayerPing[client] != entity)
    {
        return Plugin_Stop;
    }

    RemovePingEntity(entity);

    return Plugin_Stop;
}

public void RemovePing(int client)
{
    if (gI_PlayerPing[client] > 0)
    {
        RemovePingEntity(gI_PlayerPing[client]);
    }

    if (gH_PingTimer[client] != null)
    {
        RemovePingTimer(client);
    }
}

public void RemovePingEntity(int entity)
{
    AcceptEntityInput(entity, "Kill");
    gI_PlayerPing[gI_PingEntity[entity]] = 0;
    gI_PingEntity[entity]                = -1;
}

public void RemovePingTimer(int client)
{
    if (gH_PingTimer[client] != null)
    {
        delete gH_PingTimer[client];
    }

    delete gH_PingTimer[client];
}

void AddPaint(int client, float pos[3], int paint = 0, int size = 0)
{
    if (paint == 0)
    {
        paint = GetRandomInt(1, sizeof(gS_PaintColors) - 1);
    }

    // Remove oldest paint if at limit (engine removes oldest decal automatically)
    while (g_hPaintData[client].Length >= DECAL_LIMIT)
    {
        g_hPaintData[client].Erase(0);
    }

    PaintData data;
    data.x     = pos[0];
    data.y     = pos[1];
    data.z     = pos[2];
    data.color = paint;
    data.size  = size;
    g_hPaintData[client].PushArray(data);

    if (gB_PaintToAll[client])
    {
        TE_SetupPaintDecal(pos, gI_Sprites[paint - 1][size]);
        TE_SendToAll();
    }
    else
    {
        TE_SetupPaintDecal(pos, gI_Sprites[paint - 1][size]);
        TE_SendToClient(client);

        if (gI_Partner[client] != 0)
        {
            TE_SetupPaintDecal(pos, gI_Sprites[paint - 1][size]);
            TE_SendToClient(gI_Partner[client]);
        }
    }
}

void RedrawPaints(int client)
{
    if (g_hPendingPaints[client] != null) return;

    ClientCommand(client, "r_cleardecals");

    g_hPendingPaints[client] = g_hPaintData[client].Clone();
    g_hPaintData[client].Clear();
    g_iPaintLoadOffset[client] = 0;

    RequestFrame(Frame_RedrawPaintBatch, GetClientSerial(client));
}

public void Frame_RedrawPaintBatch(int serial)
{
    int client = GetClientFromSerial(serial);

    if (!client || g_hPendingPaints[client] == null)
        return;

    int batchSize = 256;
    int start     = g_iPaintLoadOffset[client];
    int end       = start + batchSize;
    int total     = g_hPendingPaints[client].Length;

    if (end > total) end = total;

    for (int i = start; i < end; i++)
    {
        PaintData data;
        g_hPendingPaints[client].GetArray(i, data, sizeof(data));

        float pos[3];
        pos[0] = data.x;
        pos[1] = data.y;
        pos[2] = data.z;

        AddPaint(client, pos, data.color, data.size);
    }
    g_iPaintLoadOffset[client] = end;

    if (end < total)
    {
        RequestFrame(Frame_RedrawPaintBatch, serial);
    }
    else
    {
        delete g_hPendingPaints[client];
        g_hPendingPaints[client]   = null;
        g_iPaintLoadOffset[client] = 0;
    }
}

void EracePaint(int client, float pos[3], int size = 0)
{
    static float radiusValues[] = { 18.0, 58.0, 154.0 };

    if (size < 0 || size >= sizeof(radiusValues)) size = 0;

    float eraserVisualRadius = radiusValues[size];
    bool  paintDeleted       = false;

    for (int i = g_hPaintData[client].Length - 1; i >= 0; i--)
    {
        PaintData data;
        g_hPaintData[client].GetArray(i, data, sizeof(data));

        float paintPos[3];
        paintPos[0]      = data.x;
        paintPos[1]      = data.y;
        paintPos[2]      = data.z;

        int paintSizeIdx = data.size;
        if (paintSizeIdx < 0 || paintSizeIdx >= sizeof(radiusValues)) paintSizeIdx = 0;

        float paintRadius   = radiusValues[paintSizeIdx];
        float eraseDistance = eraserVisualRadius;

        if (size == 2)
        {
            eraseDistance += (paintRadius * 0.9);
        }
        else if (size == 1)
        {
            eraseDistance += (paintRadius * 0.5);
        }
        else
        {
            eraseDistance += (paintRadius * 0.2);
        }

        if (GetVectorDistance(pos, paintPos) <= eraseDistance)
        {
            g_hPaintData[client].Erase(i);
            paintDeleted = true;
        }
    }

    if (paintDeleted)
    {
        RedrawPaints(client);
    }

    TE_SetupPaintDecal(pos, gI_Eraser[size]);
    TE_SendToClient(client);
}

int PrecachePaint(char[] filename)
{
    char tmpPath[PLATFORM_MAX_PATH];
    Format(tmpPath, sizeof(tmpPath), "materials/%s", filename);
    AddFileToDownloadsTable(tmpPath);

    return PrecacheDecal(filename, true);
}

enum PaintSurface
{
    PaintSurface_World,
    PaintSurface_StaticProp,
    PaintSurface_Entity
}

// "World Decal" only reaches world brushes, so the decal type follows the surface under pos:
// - static props: traces report them as the world (entity 0) with hitbox = static prop index + 1. An
//   "Entity Decal" addressed to the world with that hitbox is handed to the static prop directly, without
//   a trace on the client (a "Projected Decal" is lost on very large triangles). Props the trace does not
//   reach (no collision, or collision that does not cover the visible surface) are found in the
//   plugin's own copy of the props' visual triangles (LoadNonSolidStaticProps).
// - entities (brush models and studio models): "Entity Decal" with the entity index. Brush
//   models need the exact surface point, studio models get the decal projected onto their meshes along
//   start -> origin. The decal follows the entity when it moves.
// - world surfaces without collision: found with a visual trace (TraceVisualWorld), then a plain "World
//   Decal" - the engine places world decals by position, collision does not matter there.
// Only pos is needed, so redrawn and loaded paints find their surface the same way.
stock void TE_SetupPaintDecal(const float pos[3], int index)
{
    float dir[3];
    int   entity, hitbox;

    switch (GetPaintSurface(pos, dir, entity, hitbox))
    {
        case PaintSurface_Entity:
        {
            float start[3];
            for (int i = 0; i < 3; i++)
            {
                start[i] = pos[i] - dir[i] * 8.0;
            }

            TE_Start("Entity Decal");
            TE_WriteVector("m_vecOrigin", pos);
            TE_WriteVector("m_vecStart", start);
            TE_WriteNum("m_nEntity", entity);
            TE_WriteNum("m_nHitbox", hitbox);
            TE_WriteNum("m_nIndex", index);
        }
        case PaintSurface_StaticProp:
        {
            float start[3];
            for (int i = 0; i < 3; i++)
            {
                start[i] = pos[i] - dir[i] * 8.0;
            }

            TE_Start("Entity Decal");
            TE_WriteVector("m_vecOrigin", pos);
            TE_WriteVector("m_vecStart", start);
            TE_WriteNum("m_nEntity", 0);
            TE_WriteNum("m_nHitbox", hitbox);
            TE_WriteNum("m_nIndex", index);
        }
        default:
        {
            TE_SetupWorldDecal(pos, index);
        }
    }
}

// Finds the surface pos lies on with short traces through pos along the axes. dir = projection
// direction (into the surface, along its normal); entity / hitbox are set for PaintSurface_Entity, hitbox
// (static prop index + 1) for PaintSurface_StaticProp.
stock PaintSurface GetPaintSurface(const float pos[3], float dir[3], int &entity, int &hitbox)
{
    float axes[6][3] = { {0.0, 0.0, -1.0}, {0.0, 0.0, 1.0}, {1.0, 0.0, 0.0}, {-1.0, 0.0, 0.0}, {0.0, 1.0, 0.0}, {0.0, -1.0, 0.0} };
    float start[3], end[3], hit[3];
    bool  onWorld = false;

    for (int a = 0; a < sizeof(axes); a++)
    {
        AxisRay(pos, axes[a], start, end);
        TR_TraceRayFilter(start, end, MASK_SHOT, RayType_EndPoint, TraceEntityFilterPlayer);

        if (!TR_DidHit() || TR_StartSolid())
        {
            continue;
        }

        TR_GetEndPosition(hit);

        float dist = GetVectorDistance(hit, pos);
        if (dist > 0.5)
        {
            continue;
        }

        int ent = TR_GetEntityIndex();

        if (ent == 0 && TR_GetHitBoxIndex() == 0 && dist <= 0.05)
        {
            onWorld = true;    // exactly on a world brush; keep looking for a prop or entity touching it
            continue;
        }

        if (ent == 0 && TR_GetHitBoxIndex() > 0)
        {
            TR_GetPlaneNormal(null, dir);
            NegateVector(dir);
            hitbox = TR_GetHitBoxIndex();
            return PaintSurface_StaticProp;
        }

        if (ent > MaxClients && IsPaintableEntity(ent))
        {
            entity = ent;
            hitbox = TR_GetHitBoxIndex();
            TR_GetPlaneNormal(null, dir);
            NegateVector(dir);
            return PaintSurface_Entity;
        }
    }

    if (onWorld)
    {
        return PaintSurface_World;
    }

    // non-solid entities are not hit by MASK_SHOT traces: clip the same rays against them directly
    if (gCV_PaintNonSolid.BoolValue)
    {
        // a zero-length hull ray = a box around pos (TR_EnumerateEntitiesBox needs SourceMod 1.11)
        float mins[3] = { -2.0, -2.0, -2.0 }, maxs[3] = { 2.0, 2.0, 2.0 };

        ArrayList list = new ArrayList();
        TR_EnumerateEntitiesHull(pos, pos, mins, maxs, PARTITION_NON_STATIC_EDICTS, EnumerateNonSolid, list);

        for (int e = 0; e < list.Length; e++)
        {
            int ent = list.Get(e);

            if (EntityModel(ent) >= 0)
            {
                continue;    // tested against its visual model below
            }

            for (int a = 0; a < sizeof(axes); a++)
            {
                AxisRay(pos, axes[a], start, end);
                TR_ClipRayToEntity(start, end, MASK_ALL, RayType_EndPoint, ent);

                if (!TR_DidHit() || TR_StartSolid())
                {
                    continue;
                }

                TR_GetEndPosition(hit);
                if (GetVectorDistance(hit, pos) > 0.5)
                {
                    continue;
                }

                entity = ent;
                hitbox = TR_GetHitBoxIndex();
                TR_GetPlaneNormal(null, dir);
                NegateVector(dir);
                delete list;
                return PaintSurface_Entity;
            }
        }

        delete list;

        // on the visual model of an entity (solid or not)?
        ArrayList ents = ModelEntities();
        any       data[NS_ENT_BLOCK];
        float     best = 0.5;
        bool      found = false;

        for (int e = 0; e < ents.Length; e++)
        {
            ents.GetArray(e, data);

            if (EntitySurface(data, pos, best, dir))
            {
                entity = data[0];
                hitbox = 0;
                found  = true;
            }
        }

        if (found)
        {
            return PaintSurface_Entity;
        }

        if (FindNonSolidStaticSurface(pos, dir, hitbox))
        {
            return PaintSurface_StaticProp;
        }
    }

    return PaintSurface_World;
}

stock void AxisRay(const float pos[3], const float axis[3], float start[3], float end[3])
{
    for (int i = 0; i < 3; i++)
    {
        start[i] = pos[i] - axis[i] * 2.0;
        end[i]   = pos[i] + axis[i] * 2.0;
    }
}

// Networked, visible, not a trigger.
stock bool IsPaintableEntity(int entity)
{
    if (!IsValidEdict(entity) || !HasEntProp(entity, Prop_Send, "m_fEffects"))
    {
        return false;
    }

    if (GetEntProp(entity, Prop_Send, "m_fEffects") & PAINT_EF_NODRAW)
    {
        return false;
    }

    if (HasEntProp(entity, Prop_Send, "m_usSolidFlags") && (GetEntProp(entity, Prop_Send, "m_usSolidFlags") & PAINT_FSOLID_TRIGGER))
    {
        return false;
    }

    return true;
}

stock bool IsNonSolidEntity(int entity)
{
    if (!HasEntProp(entity, Prop_Send, "m_nSolidType"))
    {
        return false;
    }

    return GetEntProp(entity, Prop_Send, "m_nSolidType") == PAINT_SOLID_NONE ||
           (GetEntProp(entity, Prop_Send, "m_usSolidFlags") & PAINT_FSOLID_NOT_SOLID) != 0;
}

public bool EnumerateNonSolid(int entity, ArrayList list)
{
    if (entity > MaxClients && IsNonSolidEntity(entity) && IsPaintableEntity(entity))
    {
        list.Push(entity);
    }

    return true;
}

// TraceEye that also stops at non-solid entities in front of the hit (they are not hit by MASK_SHOT).
stock bool TracePaint(int client, float pos[3])
{
    if (!TraceEye(client, pos))
    {
        return false;
    }

    if (!gCV_PaintNonSolid.BoolValue)
    {
        return true;
    }

    float eye[3], angles[3], fwd[3], end[3];
    GetClientEyePosition(client, eye);
    GetClientEyeAngles(client, angles);
    GetAngleVectors(angles, fwd, NULL_VECTOR, NULL_VECTOR);

    // a solid static prop whose collision model does not follow its visual model (convex hulls that
    // bridge a curved surface): paint where the ray meets the visual surface of that prop
    for (int a = 0; a < 3; a++)
    {
        end[a] = pos[a] + fwd[a];
    }

    TR_TraceRayFilter(eye, end, MASK_SHOT, RayType_EndPoint, TraceEntityFilterPlayer);

    if (TR_DidHit() && TR_GetEntityIndex() == 0 && TR_GetHitBoxIndex() > 0)
    {
        int p = TR_GetHitBoxIndex() - 1;

        if (p < gI_NSPropCount && NSPropModel(p) >= 0)
        {
            float t = NSRayProp(p, eye, fwd, GetVectorDistance(eye, pos) + 16384.0);

            if (t >= 0.0)
            {
                for (int a = 0; a < 3; a++)
                {
                    pos[a] = eye[a] + fwd[a] * t;
                }
            }
        }
    }

    ArrayList list = new ArrayList();
    TR_EnumerateEntities(eye, pos, PARTITION_NON_STATIC_EDICTS, RayType_EndPoint, EnumerateNonSolid, list);

    float best = GetVectorDistance(eye, pos), hit[3];

    for (int e = 0; e < list.Length; e++)
    {
        int ent = list.Get(e);

        if (EntityModel(ent) >= 0)
        {
            continue;    // tested against its visual model below
        }

        TR_ClipRayToEntity(eye, pos, MASK_ALL, RayType_EndPoint, ent);

        if (!TR_DidHit() || TR_StartSolid())
        {
            continue;
        }

        TR_GetEndPosition(hit);
        float dist = GetVectorDistance(eye, hit);

        if (dist < best)
        {
            best   = dist;
            pos[0] = hit[0];
            pos[1] = hit[1];
            pos[2] = hit[2];
        }
    }

    delete list;

    // studio models of entities (solid or not): their visible surface
    ArrayList ents = ModelEntities();
    any       data[NS_ENT_BLOCK];

    for (int e = 0; e < ents.Length; e++)
    {
        ents.GetArray(e, data);
        float t = EntityRay(data, eye, fwd, best + 1.0);

        if (t >= 0.0 && t < best + 1.0)
        {
            best = t;

            for (int a = 0; a < 3; a++)
            {
                pos[a] = eye[a] + fwd[a] * t;
            }
        }
    }

    TraceNonSolidStaticProps(eye, fwd, best, pos);
    TraceVisualWorld(eye, fwd, GetVectorDistance(eye, pos) - 0.5, pos);    // world surfaces without collision

    return true;
}

// ---------------------------------------------------------------------------------------------------
// Non-solid static props
//
// A static prop without collision is not in the spatial partition, so no trace finds it. The plugin
// therefore keeps its own copy: the static prop lump of the BSP (index, origin, angles, model, solid)
// and the visual triangles of the models used by non-solid props (.mdl / .vvd / .vtx, LOD 0, body 0).
// The eye ray and stored paint positions are tested against those triangles.
// ---------------------------------------------------------------------------------------------------

// ---------------------------------------------------------------------------------------------------
// Compressed maps
//
// Maps repacked with "bspzip -repack -compress" store their lumps LZMA compressed: the fourth field of
// a lump header holds the uncompressed size and the data starts with Valve's "LZMA" header (id, size,
// packed size, 5 property bytes) followed by a raw LZMA stream. Game lumps are compressed one by one
// (flag 1). The loaders read plain lumps, so for such a map the lumps they use are decompressed once
// into data/shavit-mark/<map>.lumps, a file with the BSP layout that holds only those lumps, and that
// file is reused on later loads of the same map.
//
// Decompressing takes seconds, longer than a callback may run, so the cache is built over several
// frames with a small time budget each; the surfaces are loaded once it is complete.
// ---------------------------------------------------------------------------------------------------

#define BSP_IDENT           0x50534256   // "VBSP"
#define BSP_GAMELUMP_SPRP   0x73707270   // "sprp"
#define BSP_CACHE_MARKER    0x31435753   // "SWC1", stored in the fourCC field of lump 0 of a cache file
#define BSP_CACHE_HEADER    260          // cells: ident, version, 64 lumps, map revision, map file size
#define BSP_JOB_FRAME_TIME  0.008        // seconds of decompression per frame
#define LZMA_IDENT          0x414D5A4C   // "LZMA"
#define LZMA_MAX_SIZE       12582912     // largest lump that can be decompressed (size of the buffer)

int gI_BspUsedLumps[] = { 1, 3, 5, 6, 7, 10, 12, 13, 14, 16, 26, 33 };

// LZMA output buffer (the decoder is further below); declared here, before its first use
char  gS_LzOut[LZMA_MAX_SIZE];
int   gI_LzOutSize;

// background loading of the solid static prop models (Frame_LoadSolidPropModels)
int   gI_NSLoadCursor;

// cache build job
File  g_hBspJobIn;
File  g_hBspJobOut;
int   gI_BspJobSerial;
int   gI_BspJobItem;       // index into gI_BspUsedLumps, then the static prop game lump
int   gI_BspJobOutOfs;     // where the current item starts in the cache file
int   gI_BspJobVersion;    // lump version of the current item
int   gI_BspJobHeader[BSP_CACHE_HEADER];
bool  gB_BspJobDecoding;   // an LZMA block of the current item is being decoded
float gF_BspJobStart;
char  gS_BspJobPath[PLATFORM_MAX_PATH];
char  gS_BspJobMap[PLATFORM_MAX_PATH];

// Loads the surfaces of the current map now or, for a compressed map without cache, after the cache
// build job is done.
void LoadMapSurfaces()
{
    AbortBspJob();
    ResetNonSolidStaticProps();
    FreeVisualWorld();
    gI_BspJobSerial++;

    if (StartBspJob())
    {
        return;
    }

    LoadSurfacesLater();
}

// Each loader runs in its own frame: on big maps both together can take longer than a callback may run.
void LoadSurfacesLater()
{
    RequestFrame(Frame_LoadNonSolidStaticProps, gI_BspJobSerial);
}

void Frame_LoadNonSolidStaticProps(int serial)
{
    if (serial != gI_BspJobSerial)
    {
        return;
    }

    LoadNonSolidStaticProps();

    RequestFrame(Frame_LoadVisualWorld, serial);
}

void Frame_LoadVisualWorld(int serial)
{
    if (serial != gI_BspJobSerial)
    {
        return;
    }

    LoadVisualWorld();

    gI_NSLoadCursor = 0;
    RequestFrame(Frame_LoadSolidPropModels, serial);
}

// The visual models of solid static props, loaded in the background with a small time budget per frame.
// Paints use them where the collision model does not cover the visible surface (parts of a model left
// without collision and covered by clip brushes instead, hulls that bridge curved surfaces).
void Frame_LoadSolidPropModels(int serial)
{
    if (serial != gI_BspJobSerial)
    {
        return;
    }

    float until = GetEngineTime() + 0.005;

    while (gI_NSLoadCursor < gI_NSPropCount)
    {
        NSPropModel(gI_NSLoadCursor++);

        if (GetEngineTime() >= until)
        {
            RequestFrame(Frame_LoadSolidPropModels, serial);
            return;
        }
    }

    gI_NSLoadCursor = MaxClients + 1;
    RequestFrame(Frame_LoadEntityModels, serial);
}

// The visual models of the entities, the same way (else loaded on the first paint near them).
void Frame_LoadEntityModels(int serial)
{
    if (serial != gI_BspJobSerial)
    {
        return;
    }

    float until = GetEngineTime() + 0.005;
    int   max   = GetMaxEntities();

    while (gI_NSLoadCursor < max)
    {
        EntityModel(gI_NSLoadCursor++);

        if (GetEngineTime() >= until)
        {
            RequestFrame(Frame_LoadEntityModels, serial);
            return;
        }
    }
}

void GetMapBspPath(char[] map, int mapSize, char[] path, int pathSize, char[] cache, int cacheSize)
{
    GetCurrentMap(map, mapSize);
    FormatEx(path, pathSize, "maps/%s.bsp", map);

    char sFile[PLATFORM_MAX_PATH];
    strcopy(sFile, sizeof(sFile), map);
    ReplaceString(sFile, sizeof(sFile), "/", "_");
    BuildPath(Path_SM, cache, cacheSize, "data/shavit-mark/%s.lumps", sFile);
}

// The map file is opened directly when it is a loose file under the game directory: reads through the
// engine file system cost several times more and the loaders read field by field. Maps elsewhere in
// the search path (download, custom) go through the engine file system.
File OpenMapFile(const char[] path)
{
    File bsp = OpenFile(path, "rb");
    if (bsp == null)
    {
        bsp = OpenFile(path, "rb", true);
    }

    return bsp;
}

// Opens the BSP of the current map for the loaders, positioned at 0. Maps with compressed lumps are
// served from the cache file; null while it does not exist.
File OpenMapBsp()
{
    char sMap[PLATFORM_MAX_PATH], sPath[PLATFORM_MAX_PATH], sCache[PLATFORM_MAX_PATH];
    GetMapBspPath(sMap, sizeof(sMap), sPath, sizeof(sPath), sCache, sizeof(sCache));

    File bsp = OpenMapFile(sPath);
    if (bsp == null)
    {
        return null;
    }

    if (!BspHasCompressedLumps(bsp))
    {
        bsp.Seek(0, SEEK_SET);
        return bsp;
    }

    delete bsp;

    File cache = OpenFile(sCache, "rb");
    if (cache != null && !IsValidBspCache(cache, FileSize(sPath, true)))
    {
        delete cache;
    }

    if (cache != null)
    {
        cache.Seek(0, SEEK_SET);
    }

    return cache;
}

// Starts the cache build when the map has compressed lumps and no valid cache. Returns true when the
// job runs (the surfaces are loaded at its end).
bool StartBspJob()
{
    char sMap[PLATFORM_MAX_PATH], sPath[PLATFORM_MAX_PATH], sCache[PLATFORM_MAX_PATH];
    GetMapBspPath(sMap, sizeof(sMap), sPath, sizeof(sPath), sCache, sizeof(sCache));

    File bsp = OpenMapFile(sPath);
    if (bsp == null || !BspHasCompressedLumps(bsp))
    {
        delete bsp;
        return false;
    }

    int mapSize = FileSize(sPath, true);

    File cache = OpenFile(sCache, "rb");
    if (cache != null)
    {
        bool valid = IsValidBspCache(cache, mapSize);
        delete cache;

        if (valid)
        {
            delete bsp;
            return false;
        }
    }

    char sDir[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, sDir, sizeof(sDir), "data/shavit-mark");
    if (!DirExists(sDir))
    {
        CreateDirectory(sDir, 511);
    }

    File out = OpenFile(sCache, "wb");
    if (out == null)
    {
        delete bsp;
        LogError("Could not write %s, painting on surfaces without collision is not available on %s", sCache, sMap);
        return false;
    }

    // the real header is written at the end, so an interrupted build is not accepted as cache
    for (int i = 0; i < BSP_CACHE_HEADER; i++)
    {
        gI_BspJobHeader[i] = 0;
    }

    out.Write(gI_BspJobHeader, BSP_CACHE_HEADER, 4);

    bsp.Seek(4, SEEK_SET);
    bsp.ReadInt32(gI_BspJobHeader[1]);
    bsp.Seek(8 + 16 * 64, SEEK_SET);
    bsp.ReadInt32(gI_BspJobHeader[BSP_CACHE_HEADER - 2]);
    gI_BspJobHeader[0]                    = BSP_IDENT;
    gI_BspJobHeader[2 + 3]                = BSP_CACHE_MARKER;
    gI_BspJobHeader[BSP_CACHE_HEADER - 1] = mapSize;

    g_hBspJobIn       = bsp;
    g_hBspJobOut      = out;
    gI_BspJobItem     = 0;
    gB_BspJobDecoding = false;
    gF_BspJobStart    = GetEngineTime();
    strcopy(gS_BspJobPath, sizeof(gS_BspJobPath), sCache);
    strcopy(gS_BspJobMap, sizeof(gS_BspJobMap), sMap);

    RequestFrame(BspJobFrame, ++gI_BspJobSerial);
    return true;
}

void AbortBspJob()
{
    if (g_hBspJobOut == null)
    {
        return;
    }

    delete g_hBspJobIn;
    delete g_hBspJobOut;
    DeleteFile(gS_BspJobPath);
    gI_BspJobSerial++;
}

void BspJobFrame(int serial)
{
    if (serial != gI_BspJobSerial || g_hBspJobOut == null)
    {
        return;
    }

    float until = GetEngineTime() + BSP_JOB_FRAME_TIME;

    while (GetEngineTime() < until)
    {
        int result = BspJobStep(until);

        if (result < 0)
        {
            LogError("Could not decompress the lumps of %s, painting on surfaces without collision is not available on this map", gS_BspJobMap);
            AbortBspJob();
            return;
        }

        if (result > 0)
        {
            g_hBspJobOut.Seek(0, SEEK_SET);
            g_hBspJobOut.Write(gI_BspJobHeader, BSP_CACHE_HEADER, 4);
            delete g_hBspJobIn;
            delete g_hBspJobOut;

            LogMessage("Decompressed the lumps of %s in %.1f s (%s)", gS_BspJobMap, GetEngineTime() - gF_BspJobStart, gS_BspJobPath);
            LoadSurfacesLater();
            return;
        }
    }

    RequestFrame(BspJobFrame, serial);
}

// Works on the current item until it is done or the time is up. Returns 1 when the cache is complete,
// 0 to continue, -1 on error.
int BspJobStep(float until)
{
    File bsp = g_hBspJobIn;
    File out = g_hBspJobOut;
    int  numLumps = sizeof(gI_BspUsedLumps);

    if (gB_BspJobDecoding)
    {
        int result = LzmaRun(until);
        if (result <= 0)
        {
            return result;
        }

        WriteLzmaOutput(out);
        gB_BspJobDecoding = false;
        FinishBspJobItem(gI_LzOutSize);
        return 0;
    }

    if (gI_BspJobItem > numLumps)
    {
        return 1;
    }

    int ofs, len, compressed;

    if (gI_BspJobItem < numLumps)
    {
        bsp.Seek(8 + 16 * gI_BspUsedLumps[gI_BspJobItem], SEEK_SET);
        bsp.ReadInt32(ofs);
        bsp.ReadInt32(len);
        bsp.ReadInt32(gI_BspJobVersion);
        bsp.ReadInt32(compressed);

        if (len <= 0)
        {
            gI_BspJobItem++;
            return 0;
        }

        gI_BspJobOutOfs = out.Position;
    }
    else
    {
        // static prop game lump: a directory with only this entry, the data right behind it
        int id, flags, version;
        if (!FindStaticPropGameLump(bsp, id, flags, version, ofs, len))
        {
            gI_BspJobItem++;
            return 0;
        }

        bsp.Seek(8 + 16 * 35 + 8, SEEK_SET);
        bsp.ReadInt32(gI_BspJobVersion);
        compressed = flags & 1;

        gI_BspJobOutOfs = out.Position;
        out.WriteInt32(1);
        out.WriteInt32(id);
        out.WriteInt16(0);
        out.WriteInt16(version);
        out.WriteInt32(gI_BspJobOutOfs + 20);
        out.WriteInt32(0);
    }

    if (compressed == 0)
    {
        int size = CopyRawData(bsp, ofs, len, out);
        if (size < 0)
        {
            return -1;
        }

        FinishBspJobItem(size);
        return 0;
    }

    if (!LzmaBegin(bsp, ofs))
    {
        return -1;
    }

    gB_BspJobDecoding = true;
    return 0;
}

// Fills in the header entry of the finished item (size = data bytes written) and moves on.
void FinishBspJobItem(int size)
{
    File out = g_hBspJobOut;
    int  lump;

    if (gI_BspJobItem < sizeof(gI_BspUsedLumps))
    {
        lump = gI_BspUsedLumps[gI_BspJobItem];
    }
    else
    {
        lump = 35;
        out.Seek(gI_BspJobOutOfs + 16, SEEK_SET);
        out.WriteInt32(size);
        out.Seek(0, SEEK_END);
        size += 20;
    }

    gI_BspJobHeader[2 + 4 * lump]     = gI_BspJobOutOfs;
    gI_BspJobHeader[2 + 4 * lump + 1] = size;
    gI_BspJobHeader[2 + 4 * lump + 2] = gI_BspJobVersion;

    while (out.Position % 4 != 0)
    {
        out.WriteInt8(0);
    }

    gI_BspJobItem++;
}

bool BspHasCompressedLumps(File bsp)
{
    int ident, value;
    bsp.Seek(0, SEEK_SET);
    bsp.ReadInt32(ident);

    if (ident != BSP_IDENT)
    {
        return false;
    }

    for (int i = 0; i < sizeof(gI_BspUsedLumps); i++)
    {
        bsp.Seek(8 + 16 * gI_BspUsedLumps[i] + 12, SEEK_SET);
        bsp.ReadInt32(value);

        if (value != 0)
        {
            return true;
        }
    }

    int id, flags, version, ofs, len;
    return FindStaticPropGameLump(bsp, id, flags, version, ofs, len) && (flags & 1);
}

// Reads the game lump directory (35) and returns the 'sprp' entry.
bool FindStaticPropGameLump(File bsp, int &id, int &flags, int &version, int &ofs, int &len)
{
    int lumpOfs, lumpLen, count;
    bsp.Seek(8 + 16 * 35, SEEK_SET);
    bsp.ReadInt32(lumpOfs);
    bsp.ReadInt32(lumpLen);

    if (lumpLen < 4)
    {
        return false;
    }

    bsp.Seek(lumpOfs, SEEK_SET);
    bsp.ReadInt32(count);

    for (int i = 0; i < count && i < 1024; i++)
    {
        bsp.ReadInt32(id);
        bsp.ReadUint16(flags);
        bsp.ReadUint16(version);
        bsp.ReadInt32(ofs);
        bsp.ReadInt32(len);

        if (id == BSP_GAMELUMP_SPRP)
        {
            return true;
        }
    }

    return false;
}

bool IsValidBspCache(File cache, int mapSize)
{
    int ident, marker, size;
    cache.Seek(0, SEEK_SET);
    cache.ReadInt32(ident);
    cache.Seek(8 + 12, SEEK_SET);
    cache.ReadInt32(marker);
    cache.Seek(4 * (BSP_CACHE_HEADER - 1), SEEK_SET);
    cache.ReadInt32(size);

    return ident == BSP_IDENT && marker == BSP_CACHE_MARKER && size == mapSize;
}

int CopyRawData(File bsp, int ofs, int len, File out)
{
    int buffer[4096];
    bsp.Seek(ofs, SEEK_SET);

    for (int left = len; left > 0; )
    {
        int read = bsp.Read(buffer, left < sizeof(buffer) ? left : sizeof(buffer), 1);
        if (read <= 0)
        {
            return -1;
        }

        out.Write(buffer, read, 1);
        left -= read;
    }

    return len;
}

void WriteLzmaOutput(File out)
{
    int cells[1024];
    int size = gI_LzOutSize;
    int i = 0;

    while (i + 4 <= size)
    {
        int n = 0;
        for (; n < sizeof(cells) && i + 4 <= size; n++, i += 4)
        {
            cells[n] = (gS_LzOut[i] & 0xFF) | ((gS_LzOut[i + 1] & 0xFF) << 8) | ((gS_LzOut[i + 2] & 0xFF) << 16) | ((gS_LzOut[i + 3] & 0xFF) << 24);
        }

        out.Write(cells, n, 4);
    }

    for (; i < size; i++)
    {
        out.WriteInt8(gS_LzOut[i] & 0xFF);
    }
}

// LZMA decoder (port of the public domain reference decoder LzmaSpec.cpp by Igor Pavlov), resumable:
// LzmaBegin reads the Valve header and sets up the state, LzmaRun decodes until the time is up. The
// output buffer is the dictionary; a stream ends at the known size or at the end marker.

#define LZ_ISMATCH      0       // 12 states << 4 pos states
#define LZ_ISREP        192
#define LZ_ISREPG0      204
#define LZ_ISREPG1      216
#define LZ_ISREPG2      228
#define LZ_ISREP0LONG   240     // 12 << 4
#define LZ_POSSLOT      432     // 4 length states x 64
#define LZ_POSDEC       688     // 1 + 114
#define LZ_ALIGN        803     // 16
#define LZ_LEN          819     // choice, choice 2, low 16 x 8, mid 16 x 8, high 256
#define LZ_REPLEN       1333
#define LZ_LITERAL      1847    // 0x300 << (lc + lp)
#define LZ_MAX_LCLP     4

int  gI_LzProbs[LZ_LITERAL + (0x300 << LZ_MAX_LCLP)];
File g_hLzIn;
int  gI_LzInBuf[4096];
int  gI_LzInPos;
int  gI_LzInCount;
int  gI_LzInLeft;
int  gI_LzRange;
int  gI_LzCode;
int  gI_LzLc;
int  gI_LzLpMask;
int  gI_LzPbMask;
int  gI_LzState;
int  gI_LzRep[4];
int  gI_LzPos;

int LzReadByte()
{
    if (gI_LzInPos >= gI_LzInCount)
    {
        gI_LzInPos   = 0;
        gI_LzInCount = 0;

        if (gI_LzInLeft > 0)
        {
            gI_LzInCount = g_hLzIn.Read(gI_LzInBuf, gI_LzInLeft < sizeof(gI_LzInBuf) ? gI_LzInLeft : sizeof(gI_LzInBuf), 1);
        }

        if (gI_LzInCount <= 0)
        {
            gI_LzInCount = 0;
            return 0;
        }

        gI_LzInLeft -= gI_LzInCount;
    }

    return gI_LzInBuf[gI_LzInPos++] & 0xFF;
}

int LzBit(int p)
{
    int prob  = gI_LzProbs[p];
    int bound = (gI_LzRange >>> 11) * prob;
    int bit;

    if ((gI_LzCode ^ cellmin) < (bound ^ cellmin))    // unsigned compare
    {
        gI_LzRange    = bound;
        gI_LzProbs[p] = prob + ((2048 - prob) >> 5);
        bit = 0;
    }
    else
    {
        gI_LzRange   -= bound;
        gI_LzCode    -= bound;
        gI_LzProbs[p] = prob - (prob >> 5);
        bit = 1;
    }

    if ((gI_LzRange >>> 24) == 0)
    {
        gI_LzRange <<= 8;
        gI_LzCode = (gI_LzCode << 8) | LzReadByte();
    }

    return bit;
}

int LzDirectBits(int numBits)
{
    int res = 0;
    for (int i = 0; i < numBits; i++)
    {
        gI_LzRange = gI_LzRange >>> 1;
        gI_LzCode -= gI_LzRange;
        int t = 0 - (gI_LzCode >>> 31);
        gI_LzCode += gI_LzRange & t;

        if ((gI_LzRange >>> 24) == 0)
        {
            gI_LzRange <<= 8;
            gI_LzCode = (gI_LzCode << 8) | LzReadByte();
        }

        res = (res << 1) + t + 1;
    }

    return res;
}

int LzTree(int base, int numBits)
{
    int m = 1;
    for (int i = 0; i < numBits; i++)
    {
        m = (m << 1) + LzBit(base + m);
    }

    return m - (1 << numBits);
}

int LzTreeReverse(int base, int numBits)
{
    int m = 1, symbol = 0;
    for (int i = 0; i < numBits; i++)
    {
        int bit = LzBit(base + m);
        m = (m << 1) + bit;
        symbol |= bit << i;
    }

    return symbol;
}

int LzLength(int base, int posState)
{
    if (LzBit(base) == 0)
    {
        return LzTree(base + 2 + (posState << 3), 3);
    }

    if (LzBit(base + 1) == 0)
    {
        return 8 + LzTree(base + 130 + (posState << 3), 3);
    }

    return 16 + LzTree(base + 258, 8);
}

int LzDistance(int len)
{
    int posSlot = LzTree(LZ_POSSLOT + ((len < 3 ? len : 3) << 6), 6);
    if (posSlot < 4)
    {
        return posSlot;
    }

    int numDirectBits = (posSlot >> 1) - 1;
    int dist = (2 | (posSlot & 1)) << numDirectBits;

    if (posSlot < 14)
    {
        return dist + LzTreeReverse(LZ_POSDEC + dist - posSlot, numDirectBits);
    }

    dist += LzDirectBits(numDirectBits - 4) << 4;
    return dist + LzTreeReverse(LZ_ALIGN, 4);
}

// Reads the Valve LZMA header at ofs and prepares decoding into gS_LzOut.
bool LzmaBegin(File input, int ofs)
{
    int id, size, packed, props;
    input.Seek(ofs, SEEK_SET);
    input.ReadInt32(id);
    input.ReadInt32(size);
    input.ReadInt32(packed);
    input.ReadUint8(props);
    input.Seek(ofs + 17, SEEK_SET);    // skip the dictionary size, the whole output is the dictionary

    if (id != LZMA_IDENT || size <= 0 || size > LZMA_MAX_SIZE || packed <= 0 || props >= 9 * 5 * 5)
    {
        return false;
    }

    int lc = props % 9;
    int lp = (props / 9) % 5;
    int pb = props / 45;

    if (lc + lp > LZ_MAX_LCLP)
    {
        return false;
    }

    int numProbs = LZ_LITERAL + (0x300 << (lc + lp));
    for (int i = 0; i < numProbs; i++)
    {
        gI_LzProbs[i] = 1024;
    }

    g_hLzIn      = input;
    gI_LzInPos   = 0;
    gI_LzInCount = 0;
    gI_LzInLeft  = packed;

    // range decoder: a zero byte, then the code (big endian)
    if (LzReadByte() != 0)
    {
        return false;
    }

    gI_LzCode = 0;
    for (int i = 0; i < 4; i++)
    {
        gI_LzCode = (gI_LzCode << 8) | LzReadByte();
    }

    gI_LzRange   = -1;
    gI_LzLc      = lc;
    gI_LzLpMask  = (1 << lp) - 1;
    gI_LzPbMask  = (1 << pb) - 1;
    gI_LzState   = 0;
    gI_LzRep[0]  = 0;
    gI_LzRep[1]  = 0;
    gI_LzRep[2]  = 0;
    gI_LzRep[3]  = 0;
    gI_LzPos     = 0;
    gI_LzOutSize = size;
    return true;
}

// Returns 1 when the block is complete, 0 when the time ran out, -1 on corrupt data.
int LzmaRun(float until)
{
    int state = gI_LzState;
    int rep0 = gI_LzRep[0], rep1 = gI_LzRep[1], rep2 = gI_LzRep[2], rep3 = gI_LzRep[3];
    int pos = gI_LzPos;
    int outSize = gI_LzOutSize;
    int lc = gI_LzLc;
    int checkAt = pos + 2048;
    int result = 1;

    while (pos < outSize)
    {
        if (pos >= checkAt)
        {
            if (GetEngineTime() >= until)
            {
                result = 0;
                break;
            }

            checkAt = pos + 2048;
        }

        int posState = pos & gI_LzPbMask;

        if (LzBit(LZ_ISMATCH + (state << 4) + posState) == 0)
        {
            int prev   = 0;
            if (pos > 0)
            {
                prev = gS_LzOut[pos - 1] & 0xFF;
            }

            int probs  = LZ_LITERAL + 0x300 * (((pos & gI_LzLpMask) << lc) + (prev >> (8 - lc)));
            int symbol = 1;

            if (state >= 7)
            {
                int matchByte = gS_LzOut[pos - rep0 - 1] & 0xFF;
                do
                {
                    int matchBit = (matchByte >> 7) & 1;
                    matchByte <<= 1;
                    int bit = LzBit(probs + ((1 + matchBit) << 8) + symbol);
                    symbol = (symbol << 1) | bit;

                    if (matchBit != bit)
                    {
                        break;
                    }
                }
                while (symbol < 0x100);
            }

            while (symbol < 0x100)
            {
                symbol = (symbol << 1) | LzBit(probs + symbol);
            }

            gS_LzOut[pos++] = symbol - 0x100;
            state = (state < 4) ? 0 : ((state < 10) ? state - 3 : state - 6);
            continue;
        }

        int len;
        if (LzBit(LZ_ISREP + state) != 0)
        {
            if (pos == 0)
            {
                return -1;
            }

            if (LzBit(LZ_ISREPG0 + state) == 0)
            {
                if (LzBit(LZ_ISREP0LONG + (state << 4) + posState) == 0)
                {
                    state = (state < 7) ? 9 : 11;
                    gS_LzOut[pos] = gS_LzOut[pos - rep0 - 1];
                    pos++;
                    continue;
                }
            }
            else
            {
                int dist;
                if (LzBit(LZ_ISREPG1 + state) == 0)
                {
                    dist = rep1;
                }
                else
                {
                    if (LzBit(LZ_ISREPG2 + state) == 0)
                    {
                        dist = rep2;
                    }
                    else
                    {
                        dist = rep3;
                        rep3 = rep2;
                    }

                    rep2 = rep1;
                }

                rep1 = rep0;
                rep0 = dist;
            }

            len   = LzLength(LZ_REPLEN, posState);
            state = (state < 7) ? 8 : 11;
        }
        else
        {
            rep3  = rep2;
            rep2  = rep1;
            rep1  = rep0;
            len   = LzLength(LZ_LEN, posState);
            state = (state < 7) ? 7 : 10;
            rep0  = LzDistance(len);

            if (rep0 == -1)    // end marker
            {
                if (pos != outSize)
                {
                    return -1;
                }

                break;
            }

            if (rep0 < 0 || rep0 >= pos)
            {
                return -1;
            }
        }

        len += 2;
        if (len > outSize - pos)
        {
            len = outSize - pos;
        }

        for (int src = pos - rep0 - 1, end = pos + len; pos < end; pos++, src++)
        {
            gS_LzOut[pos] = gS_LzOut[src];
        }
    }

    gI_LzState  = state;
    gI_LzRep[0] = rep0;
    gI_LzRep[1] = rep1;
    gI_LzRep[2] = rep2;
    gI_LzRep[3] = rep3;
    gI_LzPos    = pos;
    return result;
}

stock bool ReadFloat3(File file, float vec[3])
{
    int raw;
    for (int i = 0; i < 3; i++)
    {
        if (!file.ReadInt32(raw))
        {
            return false;
        }

        vec[i] = view_as<float>(raw);
    }

    return true;
}

void ResetNonSolidStaticProps()
{
    if (g_hNSModelTris != null)
    {
        for (int i = 0; i < g_hNSModelTris.Length; i++)
        {
            ArrayList tris = g_hNSModelTris.Get(i);
            delete tris;
        }
    }

    delete g_hNSModelTris;
    delete g_hNSModelBounds;
    delete g_hNSDictModel;
    delete g_hNSDictName;
    delete g_hNSEntModels;
    g_hNSEntModels   = new StringMap();
    gI_NSModelEntsTick = -1;

    for (int i = 0; i < NS_MAX_MODEL_INDEX; i++)
    {
        gI_NSEntModelByIndex[i] = 0;
    }

    g_hNSModelTris   = new ArrayList();
    g_hNSModelBounds = new ArrayList(6);
    g_hNSDictModel   = new ArrayList();
    g_hNSDictName    = new ArrayList(ByteCountToCells(128));
    gI_NSPropCount   = 0;
    gI_NSTriCount    = 0;
}

void LoadNonSolidStaticProps()
{
    ResetNonSolidStaticProps();

    File bsp = OpenMapBsp();
    if (bsp == null)
    {
        return;
    }

    // game lump (35) -> 'sprp'
    int ident, lumpOfs, lumpLen, count;
    bsp.ReadInt32(ident);
    bsp.Seek(8 + 16 * 35, SEEK_SET);
    bsp.ReadInt32(lumpOfs);
    bsp.ReadInt32(lumpLen);

    if (ident != 0x50534256 || lumpLen < 4)
    {
        delete bsp;
        return;
    }

    bsp.Seek(lumpOfs, SEEK_SET);
    bsp.ReadInt32(count);

    int sprpOfs = 0, sprpLen = 0;
    for (int i = 0; i < count; i++)
    {
        int id, flags, version, ofs, len;
        bsp.ReadInt32(id);
        bsp.ReadUint16(flags);
        bsp.ReadUint16(version);
        bsp.ReadInt32(ofs);
        bsp.ReadInt32(len);

        if (id == 0x73707270 && !(flags & 1))    // compressed game lumps are not supported
        {
            sprpOfs = ofs;
            sprpLen = len;
        }
    }

    if (sprpLen < 12)
    {
        delete bsp;
        return;
    }

    bsp.Seek(sprpOfs, SEEK_SET);

    int dictCount;
    bsp.ReadInt32(dictCount);
    int dictOfs = sprpOfs + 4;
    bsp.Seek(dictOfs + 128 * dictCount, SEEK_SET);

    int leafCount, propCount;
    bsp.ReadInt32(leafCount);
    bsp.Seek(dictOfs + 128 * dictCount + 4 + 2 * leafCount, SEEK_SET);
    bsp.ReadInt32(propCount);

    int propOfs = dictOfs + 128 * dictCount + 4 + 2 * leafCount + 4;
    if (propCount <= 0 || dictCount <= 0)
    {
        delete bsp;
        return;
    }

    // the prop struct grew over the lump versions; the fields used here keep their offsets
    int propSize = (sprpOfs + sprpLen - propOfs) / propCount;
    if (propSize < 32)
    {
        delete bsp;
        return;
    }

    for (int i = 0; i < dictCount; i++)
    {
        char sModel[128];
        bsp.Seek(dictOfs + 128 * i, SEEK_SET);
        bsp.ReadString(sModel, sizeof(sModel), 128);
        g_hNSDictName.PushString(sModel);
        g_hNSDictModel.Push(-1);
    }

    // every prop gets the slot of its static prop index; the models of non-solid props are loaded now,
    // those of solid props when a paint needs them (see NSPropModel)
    ArrayList dictBounds = new ArrayList(7);    // per dictionary entry: hull mins, maxs, 1 = read (0 = not yet, -1 = failed)
    for (int i = 0; i < dictCount; i++)
    {
        float empty[7];
        dictBounds.PushArray(empty);
    }

    for (int i = 0; i < propCount && gI_NSPropCount < NS_MAX_PROPS; i++)
    {
        float origin[3], angles[3];
        int   propType, solid;

        bsp.Seek(propOfs + propSize * i, SEEK_SET);
        ReadFloat3(bsp, origin);
        ReadFloat3(bsp, angles);
        bsp.ReadUint16(propType);
        bsp.Seek(propOfs + propSize * i + 30, SEEK_SET);
        bsp.ReadUint8(solid);

        int n = gI_NSPropCount++;
        gI_NSPropIndex[n] = i;
        gI_NSPropDict[n]  = propType;
        gI_NSPropModel[n] = -2;
        gF_NSPropRadius[n] = 0.0;

        if (propType < 0 || propType >= dictCount)
        {
            continue;
        }

        float bounds[6];
        if (solid == PAINT_SOLID_NONE)
        {
            int model = NSLoadDictModel(propType);
            if (model < 0)
            {
                continue;
            }

            gI_NSPropModel[n] = model;
            g_hNSModelBounds.GetArray(model, bounds);
        }
        else
        {
            float entry[7];
            dictBounds.GetArray(propType, entry);

            if (entry[6] == 0.0)
            {
                char sModel[128];
                g_hNSDictName.GetString(propType, sModel, sizeof(sModel));
                entry[6] = ReadModelBounds(sModel, bounds) ? 1.0 : -1.0;

                for (int a = 0; a < 6; a++)
                {
                    entry[a] = bounds[a];
                }

                dictBounds.SetArray(propType, entry);
            }

            if (entry[6] < 0.0)
            {
                continue;
            }

            for (int a = 0; a < 6; a++)
            {
                bounds[a] = entry[a];
            }

            gI_NSPropModel[n] = -1;
        }

        float fwd[3], right[3], up[3];
        GetAngleVectors(angles, fwd, right, up);

        float center[3], size[3];
        for (int a = 0; a < 3; a++)
        {
            gF_NSPropOrigin[n][a]   = origin[a];
            gF_NSPropAxes[n][a]     = fwd[a];
            gF_NSPropAxes[n][3 + a] = -right[a];
            gF_NSPropAxes[n][6 + a] = up[a];
            center[a]               = (bounds[a] + bounds[3 + a]) * 0.5;
            size[a]                 = bounds[3 + a] - bounds[a];
        }

        NSLocalToWorld(n, center, gF_NSPropCenter[n], true);
        gF_NSPropRadius[n] = GetVectorLength(size) * 0.5 + 1.0;
    }

    delete dictBounds;
    delete bsp;
}

// Loads the triangles of a dictionary model once; returns its model index or -2.
int NSLoadDictModel(int dict)
{
    int model = g_hNSDictModel.Get(dict);
    if (model != -1)
    {
        return model;
    }

    char sModel[128];
    g_hNSDictName.GetString(dict, sModel, sizeof(sModel));

    float     bounds[6];
    ArrayList tris = LoadModelTriangles(sModel, bounds);

    if (tris != null && gI_NSTriCount + tris.Length > NS_MAX_TOTAL_TRIS)
    {
        delete tris;
    }

    if (tris == null)
    {
        model = -2;
    }
    else
    {
        gI_NSTriCount += tris.Length;
        model          = g_hNSModelTris.Push(tris);
        g_hNSModelBounds.PushArray(bounds);
    }

    g_hNSDictModel.Set(dict, model);
    return model;
}

// Model index of a prop slot, loading the model of a solid prop on first use; < 0 = none.
int NSPropModel(int p)
{
    if (gI_NSPropModel[p] == -1)
    {
        gI_NSPropModel[p] = NSLoadDictModel(gI_NSPropDict[p]);
    }

    return gI_NSPropModel[p];
}

// Hull bounds from the .mdl header (read front to back, no copy needed).
bool ReadModelBounds(const char[] sModel, float bounds[6])
{
    File mdl = OpenFile(sModel, "rb", true);
    if (mdl == null)
    {
        return false;
    }

    int  id, version;
    float mins[3], maxs[3];
    mdl.ReadInt32(id);
    mdl.ReadInt32(version);
    mdl.Seek(104, SEEK_SET);
    bool ok = id == 0x54534449 && ReadFloat3(mdl, mins) && ReadFloat3(mdl, maxs);
    delete mdl;

    for (int a = 0; a < 3; a++)
    {
        bounds[a]     = mins[a];
        bounds[3 + a] = maxs[a];
    }

    return ok;
}

// Model files packed into a compressed map are read through a decompressing handle that replays the
// whole file on every larger backward seek. The parser seeks a lot, so the file is first copied
// front to back into a plain file under data/shavit-mark/ and parsed from there.
File OpenModelFile(const char[] path, const char[] ext)
{
    File src = OpenFile(path, "rb", true);
    if (src == null)
    {
        return null;
    }

    char sCopy[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, sCopy, sizeof(sCopy), "data/shavit-mark");
    if (!DirExists(sCopy))
    {
        CreateDirectory(sCopy, 511);
    }

    BuildPath(Path_SM, sCopy, sizeof(sCopy), "data/shavit-mark/model_copy.%s", ext);

    File dst = OpenFile(sCopy, "wb");
    if (dst == null)
    {
        src.Seek(0, SEEK_SET);
        return src;
    }

    // ReadString with a count reads a block in one call (File.Read goes through the handle per element)
    char block[16384];
    int  cells[4096], read;
    while ((read = src.ReadString(block, sizeof(block), sizeof(block) - 4)) > 0)
    {
        int n = read / 4;
        for (int i = 0; i < n; i++)
        {
            cells[i] = (block[4 * i] & 0xFF) | ((block[4 * i + 1] & 0xFF) << 8) | ((block[4 * i + 2] & 0xFF) << 16) | ((block[4 * i + 3] & 0xFF) << 24);
        }

        dst.Write(cells, n, 4);

        for (int i = 4 * n; i < read; i++)
        {
            dst.WriteInt8(block[i] & 0xFF);
        }
    }

    delete src;
    delete dst;
    return OpenFile(sCopy, "rb");
}

// Visual triangles of a model (body 0, LOD 0) in model space. bounds = hull mins, maxs.
ArrayList LoadModelTriangles(const char[] sModel, float bounds[6])
{
    char sBase[PLATFORM_MAX_PATH], sPath[PLATFORM_MAX_PATH];
    strcopy(sBase, sizeof(sBase), sModel);

    int len = strlen(sBase);
    if (len < 5 || !StrEqual(sBase[len - 4], ".mdl", false))
    {
        return null;
    }

    sBase[len - 4] = '\0';

    // --- .mdl: hull and, per mesh, the index of its first vertex in the .vvd
    File mdl = OpenModelFile(sModel, "mdl");
    if (mdl == null)
    {
        return null;
    }

    int id, version, numBodyParts, bodyPartIndex;
    mdl.ReadInt32(id);
    mdl.ReadInt32(version);

    if (id != 0x54534449 || version < 44 || version > 48)
    {
        delete mdl;
        return null;
    }

    float mins[3], maxs[3];
    mdl.Seek(104, SEEK_SET);
    ReadFloat3(mdl, mins);
    ReadFloat3(mdl, maxs);

    for (int a = 0; a < 3; a++)
    {
        bounds[a]     = mins[a];
        bounds[3 + a] = maxs[a];
    }

    mdl.Seek(232, SEEK_SET);
    mdl.ReadInt32(numBodyParts);
    mdl.ReadInt32(bodyPartIndex);

    ArrayList meshBase = new ArrayList();

    for (int b = 0; b < numBodyParts; b++)
    {
        int bodyPart = bodyPartIndex + 16 * b;
        int numModels, base, modelIndex;

        mdl.Seek(bodyPart + 4, SEEK_SET);
        mdl.ReadInt32(numModels);
        mdl.ReadInt32(base);
        mdl.ReadInt32(modelIndex);

        if (numModels < 1)
        {
            continue;
        }

        int model = bodyPart + modelIndex;
        int numMeshes, meshIndex, numVertices, vertexIndex;

        mdl.Seek(model + 72, SEEK_SET);
        mdl.ReadInt32(numMeshes);
        mdl.ReadInt32(meshIndex);
        mdl.ReadInt32(numVertices);
        mdl.ReadInt32(vertexIndex);

        for (int m = 0; m < numMeshes; m++)
        {
            int vertexOffset;
            mdl.Seek(model + meshIndex + 116 * m + 12, SEEK_SET);
            mdl.ReadInt32(vertexOffset);
            meshBase.Push(vertexIndex / 48 + vertexOffset);
        }
    }

    delete mdl;

    // --- .vvd: positions + normals of LOD 0
    FormatEx(sPath, sizeof(sPath), "%s.vvd", sBase);
    File vvd = OpenModelFile(sPath, "vvd");
    if (vvd == null)
    {
        delete meshBase;
        return null;
    }

    int numVerts, numFixups, fixupStart, vertexStart;
    vvd.ReadInt32(id);
    vvd.Seek(16, SEEK_SET);
    vvd.ReadInt32(numVerts);
    vvd.Seek(48, SEEK_SET);
    vvd.ReadInt32(numFixups);
    vvd.ReadInt32(fixupStart);
    vvd.ReadInt32(vertexStart);

    if (id != 0x56534449 || numVerts <= 0 || numVerts > 65536)
    {
        delete vvd;
        delete meshBase;
        return null;
    }

    ArrayList verts = new ArrayList(6);
    int       raw[12];
    float     vert[6];

    if (numFixups == 0)
    {
        vvd.Seek(vertexStart, SEEK_SET);

        for (int i = 0; i < numVerts; i++)
        {
            vvd.Read(raw, 12, 4);

            for (int a = 0; a < 6; a++)
            {
                vert[a] = view_as<float>(raw[4 + a]);
            }

            verts.PushArray(vert);
        }
    }
    else
    {
        for (int f = 0; f < numFixups; f++)
        {
            int lod, source, num;
            vvd.Seek(fixupStart + 12 * f, SEEK_SET);
            vvd.ReadInt32(lod);
            vvd.ReadInt32(source);
            vvd.ReadInt32(num);
            vvd.Seek(vertexStart + 48 * source, SEEK_SET);

            for (int i = 0; i < num && verts.Length < numVerts; i++)
            {
                vvd.Read(raw, 12, 4);

                for (int a = 0; a < 6; a++)
                {
                    vert[a] = view_as<float>(raw[4 + a]);
                }

                verts.PushArray(vert);
            }
        }
    }

    delete vvd;

    // --- .vtx: triangle indices
    static char sExt[][] = { ".dx90.vtx", ".dx80.vtx", ".sw.vtx", ".vtx" };
    File        vtx      = null;

    for (int i = 0; i < sizeof(sExt) && vtx == null; i++)
    {
        FormatEx(sPath, sizeof(sPath), "%s%s", sBase, sExt[i]);
        if (FileExists(sPath, true))
        {
            vtx = OpenModelFile(sPath, "vtx");
        }
    }

    if (vtx == null)
    {
        delete verts;
        delete meshBase;
        return null;
    }

    ArrayList tris    = new ArrayList(NS_TRI_BLOCK);
    ArrayList sgVerts = new ArrayList();
    ArrayList sgIndex = new ArrayList();
    bool      ok      = true;
    int       mesh    = 0;
    int       vtxBodyParts, vtxBodyPartOfs;

    vtx.Seek(28, SEEK_SET);
    vtx.ReadInt32(vtxBodyParts);
    vtx.ReadInt32(vtxBodyPartOfs);

    for (int b = 0; b < vtxBodyParts && ok; b++)
    {
        int bodyPart = vtxBodyPartOfs + 8 * b;
        int numModels, modelOfs, numLods, lodOfs, numMeshes, meshOfs;

        vtx.Seek(bodyPart, SEEK_SET);
        vtx.ReadInt32(numModels);
        vtx.ReadInt32(modelOfs);

        if (numModels < 1)
        {
            continue;
        }

        int model = bodyPart + modelOfs;
        vtx.Seek(model, SEEK_SET);
        vtx.ReadInt32(numLods);
        vtx.ReadInt32(lodOfs);

        int lod = model + lodOfs;
        vtx.Seek(lod, SEEK_SET);
        vtx.ReadInt32(numMeshes);
        vtx.ReadInt32(meshOfs);

        for (int m = 0; m < numMeshes && ok; m++, mesh++)
        {
            if (mesh >= meshBase.Length)
            {
                ok = false;
                break;
            }

            int base    = meshBase.Get(mesh);
            int meshPos = lod + meshOfs + 9 * m;
            int numGroups, groupOfs;

            vtx.Seek(meshPos, SEEK_SET);
            vtx.ReadInt32(numGroups);
            vtx.ReadInt32(groupOfs);

            for (int g = 0; g < numGroups && ok; g++)
            {
                int group = meshPos + groupOfs + 25 * g;
                int numGroupVerts, vertOfs, numIndices, indexOfs, numStrips, stripOfs;

                vtx.Seek(group, SEEK_SET);
                vtx.ReadInt32(numGroupVerts);
                vtx.ReadInt32(vertOfs);
                vtx.ReadInt32(numIndices);
                vtx.ReadInt32(indexOfs);
                vtx.ReadInt32(numStrips);
                vtx.ReadInt32(stripOfs);

                sgVerts.Clear();
                sgIndex.Clear();

                for (int i = 0; i < numGroupVerts; i++)
                {
                    int orig;
                    vtx.Seek(group + vertOfs + 9 * i + 4, SEEK_SET);
                    vtx.ReadUint16(orig);
                    sgVerts.Push(base + orig);
                }

                vtx.Seek(group + indexOfs, SEEK_SET);
                for (int i = 0; i < numIndices; i++)
                {
                    int index;
                    vtx.ReadUint16(index);
                    sgIndex.Push(index);
                }

                for (int s = 0; s < numStrips && ok; s++)
                {
                    int strip = group + stripOfs + 27 * s;
                    int stripIndices, stripIndexOfs, stripFlags;

                    vtx.Seek(strip, SEEK_SET);
                    vtx.ReadInt32(stripIndices);
                    vtx.ReadInt32(stripIndexOfs);
                    vtx.Seek(strip + 18, SEEK_SET);
                    vtx.ReadUint8(stripFlags);

                    bool list = (stripFlags & 1) != 0;
                    int  step = list ? 3 : 1;

                    for (int i = 0; i + 2 < stripIndices && ok; i += step)
                    {
                        int k0 = stripIndexOfs + i, k1 = k0 + 1, k2 = k0 + 2;

                        if (!list && (i & 1))
                        {
                            k0 = k1;
                            k1 = stripIndexOfs + i;
                        }

                        if (k2 >= sgIndex.Length || k0 >= sgIndex.Length || k1 >= sgIndex.Length)
                        {
                            ok = false;
                            break;
                        }

                        ok = AddModelTriangle(tris, verts, sgVerts, sgIndex.Get(k0), sgIndex.Get(k1), sgIndex.Get(k2));
                    }
                }
            }
        }
    }

    delete vtx;
    delete verts;
    delete meshBase;
    delete sgVerts;
    delete sgIndex;

    if (!ok || tris.Length == 0)
    {
        delete tris;
        return null;
    }

    return tris;
}

bool AddModelTriangle(ArrayList tris, ArrayList verts, ArrayList groupVerts, int i0, int i1, int i2)
{
    if (tris.Length >= NS_MAX_MODEL_TRIS)
    {
        return false;
    }

    int idx[3];
    idx[0] = i0;
    idx[1] = i1;
    idx[2] = i2;

    float tri[NS_TRI_BLOCK], vert[6], normalSum[3];

    for (int k = 0; k < 3; k++)
    {
        if (idx[k] < 0 || idx[k] >= groupVerts.Length)
        {
            return false;
        }

        int v = groupVerts.Get(idx[k]);
        if (v < 0 || v >= verts.Length)
        {
            return false;
        }

        verts.GetArray(v, vert);

        for (int a = 0; a < 3; a++)
        {
            tri[3 * k + a] = vert[a];
            normalSum[a]  += vert[3 + a];
        }
    }

    // geometric normal, on the side of the vertex normals
    float e1[3], e2[3], normal[3];
    for (int a = 0; a < 3; a++)
    {
        e1[a] = tri[3 + a] - tri[a];
        e2[a] = tri[6 + a] - tri[a];
    }

    GetVectorCrossProduct(e1, e2, normal);
    if (NormalizeVector(normal, normal) < 0.000001)
    {
        return true;    // degenerate triangle
    }

    if (GetVectorDotProduct(normal, normalSum) < 0.0)
    {
        NegateVector(normal);
    }

    for (int a = 0; a < 3; a++)
    {
        tri[9 + a] = normal[a];
    }

    tris.PushArray(tri);
    return true;
}

stock void NSWorldToLocal(int prop, const float world[3], float local[3], bool point)
{
    float d[3];
    for (int a = 0; a < 3; a++)
    {
        d[a] = point ? world[a] - gF_NSPropOrigin[prop][a] : world[a];
    }

    for (int a = 0; a < 3; a++)
    {
        local[a] = d[0] * gF_NSPropAxes[prop][3 * a] + d[1] * gF_NSPropAxes[prop][3 * a + 1] + d[2] * gF_NSPropAxes[prop][3 * a + 2];
    }
}

stock void NSLocalToWorld(int prop, const float local[3], float world[3], bool point)
{
    for (int a = 0; a < 3; a++)
    {
        world[a] = local[0] * gF_NSPropAxes[prop][a] + local[1] * gF_NSPropAxes[prop][3 + a] + local[2] * gF_NSPropAxes[prop][6 + a];

        if (point)
        {
            world[a] += gF_NSPropOrigin[prop][a];
        }
    }
}

// Eye ray against the visual triangles of the static props whose models are loaded (all non-solid ones,
// solid ones once needed). Only triangles facing the ray count (decals are projected onto those). pos is
// replaced when something is hit closer than maxDist.
stock bool TraceNonSolidStaticProps(const float start[3], const float dir[3], float maxDist, float pos[3])
{
    float best  = maxDist;
    bool  found = false;

    for (int p = 0; p < gI_NSPropCount; p++)
    {
        if (gI_NSPropModel[p] < 0)
        {
            continue;
        }

        float t = NSRayProp(p, start, dir, best);
        if (t >= 0.0)
        {
            best  = t;
            found = true;
        }
    }

    if (found)
    {
        for (int a = 0; a < 3; a++)
        {
            pos[a] = start[a] + dir[a] * best;
        }
    }

    return found;
}

// Distance along the ray to the nearest visual triangle of one prop (facing the ray, closer than maxDist),
// or -1.0. The prop's model must be loaded.
stock float NSRayProp(int p, const float start[3], const float dir[3], float maxDist)
{
    float best = maxDist;
    float o[3], d[3];

    // bounding sphere
    float radius = gF_NSPropRadius[p];
    float cx    = gF_NSPropCenter[p][0] - start[0];
    float cy    = gF_NSPropCenter[p][1] - start[1];
    float cz    = gF_NSPropCenter[p][2] - start[2];
    float along = cx * dir[0] + cy * dir[1] + cz * dir[2];
    if (along < -radius || along > best + radius)
    {
        return -1.0;
    }

    if (cx * cx + cy * cy + cz * cz - along * along > radius * radius)
    {
        return -1.0;
    }

    NSWorldToLocal(p, start, o, true);
    NSWorldToLocal(p, dir, d, false);

    return NSRayModel(gI_NSPropModel[p], o, d, maxDist);
}

// Distance along a ray in model space (o, d; t keeps the world scale of d) to the nearest visual triangle
// of a loaded model facing the ray, closer than maxDist, or -1.0.
stock float NSRayModel(int model, const float o[3], const float d[3], float maxDist)
{
    float best = maxDist;
    bool  found = false;
    float tri[NS_TRI_BLOCK], bounds[6];

    // hull box
    g_hNSModelBounds.GetArray(model, bounds);

    float tNear = 0.0, tFar = best;
    bool  miss  = false;

    for (int a = 0; a < 3 && !miss; a++)
    {
        if (FloatAbs(d[a]) < 0.000001)
        {
            miss = (o[a] < bounds[a] - 1.0 || o[a] > bounds[3 + a] + 1.0);
            continue;
        }

        float t1 = (bounds[a] - 1.0 - o[a]) / d[a];
        float t2 = (bounds[3 + a] + 1.0 - o[a]) / d[a];

        if (t1 > t2)
        {
            float tmp = t1;
            t1        = t2;
            t2        = tmp;
        }

        if (t1 > tNear) tNear = t1;
        if (t2 < tFar) tFar = t2;

        miss = (tNear > tFar);
    }

    if (miss)
    {
        return -1.0;
    }

    ArrayList tris = g_hNSModelTris.Get(model);
    int       n    = tris.Length;

    for (int i = 0; i < n; i++)
    {
        tris.GetArray(i, tri);

        // facing the ray?
        if (tri[9] * d[0] + tri[10] * d[1] + tri[11] * d[2] >= 0.0)
        {
            continue;
        }

        // Moeller-Trumbore
        float e1x = tri[3] - tri[0], e1y = tri[4] - tri[1], e1z = tri[5] - tri[2];
        float e2x = tri[6] - tri[0], e2y = tri[7] - tri[1], e2z = tri[8] - tri[2];
        float px = d[1] * e2z - d[2] * e2y, py = d[2] * e2x - d[0] * e2z, pz = d[0] * e2y - d[1] * e2x;
        float det = e1x * px + e1y * py + e1z * pz;

        if (FloatAbs(det) < 0.0000001)
        {
            continue;
        }

        float inv = 1.0 / det;
        float tx = o[0] - tri[0], ty = o[1] - tri[1], tz = o[2] - tri[2];
        float u = (tx * px + ty * py + tz * pz) * inv;

        if (u < 0.0 || u > 1.0)
        {
            continue;
        }

        float qx = ty * e1z - tz * e1y, qy = tz * e1x - tx * e1z, qz = tx * e1y - ty * e1x;
        float v = (d[0] * qx + d[1] * qy + d[2] * qz) * inv;

        if (v < 0.0 || u + v > 1.0)
        {
            continue;
        }

        float t = (e2x * qx + e2y * qy + e2z * qz) * inv;

        if (t > 0.0 && t < best)
        {
            best  = t;
            found = true;
        }
    }

    return found ? best : -1.0;
}

// Is pos on a visual triangle of a static prop (models of solid props near pos are loaded as needed)?
// dir = projection direction (into the surface), hitbox = static prop index + 1 (what "Entity Decal"
// expects for static props).
stock bool FindNonSolidStaticSurface(const float pos[3], float dir[3], int &hitbox)
{
    float best  = 0.5;
    bool  found = false;
    float local[3], bounds[6], normal[3];

    for (int p = 0; p < gI_NSPropCount; p++)
    {
        float radius = gF_NSPropRadius[p] + 1.0;
        float cx = pos[0] - gF_NSPropCenter[p][0];
        float cy = pos[1] - gF_NSPropCenter[p][1];
        float cz = pos[2] - gF_NSPropCenter[p][2];

        if (gI_NSPropModel[p] == -2 || cx * cx + cy * cy + cz * cz > radius * radius)
        {
            continue;
        }

        NSWorldToLocal(p, pos, local, true);

        // hull box before the (possibly first) model load
        if (gI_NSPropModel[p] >= 0)
        {
            g_hNSModelBounds.GetArray(gI_NSPropModel[p], bounds);

            if (local[0] < bounds[0] - 1.0 || local[0] > bounds[3] + 1.0 ||
                local[1] < bounds[1] - 1.0 || local[1] > bounds[4] + 1.0 ||
                local[2] < bounds[2] - 1.0 || local[2] > bounds[5] + 1.0)
            {
                continue;
            }
        }

        if (NSPropModel(p) < 0)
        {
            continue;
        }

        float dist;
        if (!NSModelSurface(gI_NSPropModel[p], local, best, dist, normal))
        {
            continue;
        }

        best   = dist;
        found  = true;
        hitbox = gI_NSPropIndex[p] + 1;

        NSLocalToWorld(p, normal, dir, false);
        NegateVector(dir);
    }

    return found;
}

// Is a point in model space on a visual triangle of a loaded model (closer than maxDist to its plane)?
// dist / normal of the closest one, in model space.
stock bool NSModelSurface(int model, const float local[3], float maxDist, float &dist, float normal[3])
{
    float best  = maxDist;
    bool  found = false;
    float tri[NS_TRI_BLOCK], bounds[6];

    g_hNSModelBounds.GetArray(model, bounds);

    if (local[0] < bounds[0] - 1.0 || local[0] > bounds[3] + 1.0 ||
        local[1] < bounds[1] - 1.0 || local[1] > bounds[4] + 1.0 ||
        local[2] < bounds[2] - 1.0 || local[2] > bounds[5] + 1.0)
    {
        return false;
    }

    ArrayList tris = g_hNSModelTris.Get(model);
    int       n    = tris.Length;

    for (int i = 0; i < n; i++)
    {
        tris.GetArray(i, tri);

        float plane = (local[0] - tri[0]) * tri[9] + (local[1] - tri[1]) * tri[10] + (local[2] - tri[2]) * tri[11];
        if (FloatAbs(plane) >= best)
        {
            continue;
        }

        // point projected onto the plane inside the triangle (0.25 units of slack at the edges)?
        float q[3], g[3], e1[3], e2[3];
        for (int a = 0; a < 3; a++)
        {
            q[a]  = local[a] - tri[9 + a] * plane;
            e1[a] = tri[3 + a] - tri[a];
            e2[a] = tri[6 + a] - tri[a];
        }

        GetVectorCrossProduct(e1, e2, g);
        NormalizeVector(g, g);

        bool inside = true;
        for (int k = 0; k < 3 && inside; k++)
        {
            int   k1 = (k + 1) % 3;
            float edge[3], rel[3], cross[3];

            for (int a = 0; a < 3; a++)
            {
                edge[a] = tri[3 * k1 + a] - tri[3 * k + a];
                rel[a]  = q[a] - tri[3 * k + a];
            }

            float edgeLen = GetVectorLength(edge);
            GetVectorCrossProduct(edge, rel, cross);
            inside = (edgeLen > 0.0 && GetVectorDotProduct(cross, g) / edgeLen >= -0.25);
        }

        if (!inside)
        {
            continue;
        }

        best  = FloatAbs(plane);
        found = true;

        for (int a = 0; a < 3; a++)
        {
            normal[a] = tri[9 + a];
        }
    }

    dist = best;
    return found;
}

// ---------------------------------------------------------------------------------------------------
// Entities with a studio model whose collision does not match it (prop_dynamic without a collision
// model and player clips around it, ...). Traces miss or stop in front of the visible surface, so the eye
// ray and stored paint positions are tested against the visual triangles, as for static props. Only
// models with one bone (no skeletal animation); origin, angles and scale are read when needed, so
// moving entities work too.
// ---------------------------------------------------------------------------------------------------

// Visual model of an entity, cached per model precache index; < 0 = none or unusable.
int EntityModel(int entity)
{
    if (entity <= MaxClients || !IsValidEdict(entity) || !HasEntProp(entity, Prop_Send, "m_nModelIndex"))
    {
        return -2;
    }

    int index = GetEntProp(entity, Prop_Send, "m_nModelIndex");
    if (index <= 0 || index >= NS_MAX_MODEL_INDEX)
    {
        return -2;
    }

    if (gI_NSEntModelByIndex[index] == 0)
    {
        gI_NSEntModelByIndex[index] = EntityVisualModel(entity) + 3;    // stored + 3, 0 = not checked yet
    }

    return gI_NSEntModelByIndex[index] - 3;
}

// The entities with a usable visual model and their current placement, collected once per tick. The
// spatial partition is not asked: for entities without collision its box does not cover the whole model.
ArrayList ModelEntities()
{
    int tick = GetGameTickCount();

    if (g_hNSModelEnts != null && tick == gI_NSModelEntsTick)
    {
        return g_hNSModelEnts;
    }

    if (g_hNSModelEnts == null)
    {
        g_hNSModelEnts = new ArrayList(NS_ENT_BLOCK);
    }

    g_hNSModelEnts.Clear();
    gI_NSModelEntsTick = tick;

    int max = GetMaxEntities();
    any data[NS_ENT_BLOCK];

    for (int ent = MaxClients + 1; ent < max; ent++)
    {
        int model = EntityModel(ent);
        if (model < 0 || !IsPaintableEntity(ent))
        {
            continue;
        }

        float origin[3], axes[9], scale, bounds[6], center[3], size[3];
        EntityPlacement(ent, origin, axes, scale);
        g_hNSModelBounds.GetArray(model, bounds);

        for (int a = 0; a < 3; a++)
        {
            center[a] = (bounds[a] + bounds[3 + a]) * 0.5 * scale;
            size[a]   = bounds[3 + a] - bounds[a];
        }

        data[0] = ent;
        data[1] = model;
        data[14] = scale;
        data[18] = (GetVectorLength(size) * 0.5 + 1.0) * scale;

        for (int a = 0; a < 3; a++)
        {
            data[2 + a]  = origin[a];
            data[15 + a] = origin[a] + center[0] * axes[a] + center[1] * axes[3 + a] + center[2] * axes[6 + a];
        }

        for (int a = 0; a < 9; a++)
        {
            data[5 + a] = axes[a];
        }

        g_hNSModelEnts.PushArray(data);
    }

    return g_hNSModelEnts;
}

// Model index of an entity's studio model, loaded on first use; < 0 = none or unusable.
int EntityVisualModel(int entity)
{
    if (!HasEntProp(entity, Prop_Data, "m_ModelName"))
    {
        return -2;
    }

    char sModel[PLATFORM_MAX_PATH];
    GetEntPropString(entity, Prop_Data, "m_ModelName", sModel, sizeof(sModel));

    int len = strlen(sModel);
    if (len < 5 || !StrEqual(sModel[len - 4], ".mdl", false))
    {
        return -2;
    }

    int model;
    if (g_hNSEntModels.GetValue(sModel, model))
    {
        return model;
    }

    model = -2;

    if (ModelBoneCount(sModel) == 1)
    {
        float     bounds[6];
        ArrayList tris = LoadModelTriangles(sModel, bounds);

        if (tris != null && gI_NSTriCount + tris.Length > NS_MAX_TOTAL_TRIS)
        {
            delete tris;
        }

        if (tris != null)
        {
            gI_NSTriCount += tris.Length;
            model          = g_hNSModelTris.Push(tris);
            g_hNSModelBounds.PushArray(bounds);
        }
    }

    g_hNSEntModels.SetValue(sModel, model);
    return model;
}

int ModelBoneCount(const char[] sModel)
{
    File mdl = OpenFile(sModel, "rb", true);
    if (mdl == null)
    {
        return 0;
    }

    int id, bones;
    mdl.ReadInt32(id);
    mdl.Seek(156, SEEK_SET);
    bool ok = mdl.ReadInt32(bones);
    delete mdl;

    return (ok && id == 0x54534449) ? bones : 0;
}

// Current placement of an entity: origin, axes (forward, left, up) and model scale.
stock void EntityPlacement(int entity, float origin[3], float axes[9], float &scale)
{
    float angles[3], fwd[3], right[3], up[3];
    GetEntPropVector(entity, Prop_Data, "m_vecAbsOrigin", origin);
    GetEntPropVector(entity, Prop_Data, "m_angAbsRotation", angles);
    GetAngleVectors(angles, fwd, right, up);

    for (int a = 0; a < 3; a++)
    {
        axes[a]     = fwd[a];
        axes[3 + a] = -right[a];
        axes[6 + a] = up[a];
    }

    scale = 1.0;
    if (HasEntProp(entity, Prop_Send, "m_flModelScale"))
    {
        scale = GetEntPropFloat(entity, Prop_Send, "m_flModelScale");
        if (scale <= 0.0)
        {
            scale = 1.0;
        }
    }
}

// World -> model space of a ModelEntities() entry; scaled down by the model scale, so distances along a
// ray stay in world units.
stock void EntityToLocal(const any[] data, const float world[3], float local[3], bool point)
{
    float d[3];
    for (int a = 0; a < 3; a++)
    {
        d[a] = point ? world[a] - view_as<float>(data[2 + a]) : world[a];
    }

    for (int a = 0; a < 3; a++)
    {
        local[a] = (d[0] * view_as<float>(data[5 + 3 * a]) + d[1] * view_as<float>(data[6 + 3 * a]) + d[2] * view_as<float>(data[7 + 3 * a])) / view_as<float>(data[14]);
    }
}

// Distance along the eye ray to the visual surface of a ModelEntities() entry, or -1.0.
stock float EntityRay(const any[] data, const float start[3], const float dir[3], float maxDist)
{
    // bounding sphere
    float radius = data[18];
    float cx    = view_as<float>(data[15]) - start[0];
    float cy    = view_as<float>(data[16]) - start[1];
    float cz    = view_as<float>(data[17]) - start[2];
    float along = cx * dir[0] + cy * dir[1] + cz * dir[2];

    if (along < -radius || along > maxDist + radius || cx * cx + cy * cy + cz * cz - along * along > radius * radius)
    {
        return -1.0;
    }

    float o[3], d[3];
    EntityToLocal(data, start, o, true);
    EntityToLocal(data, dir, d, false);

    return NSRayModel(data[1], o, d, maxDist);
}

// Is pos on the visual surface of a ModelEntities() entry (closer than maxDist)? dir = projection direction.
stock bool EntitySurface(const any[] data, const float pos[3], float &maxDist, float dir[3])
{
    float radius = view_as<float>(data[18]) + 1.0;
    float cx     = pos[0] - view_as<float>(data[15]);
    float cy     = pos[1] - view_as<float>(data[16]);
    float cz     = pos[2] - view_as<float>(data[17]);

    if (cx * cx + cy * cy + cz * cz > radius * radius)
    {
        return false;
    }

    float local[3], normal[3], dist, scale = data[14];
    EntityToLocal(data, pos, local, true);

    if (!NSModelSurface(data[1], local, maxDist / scale, dist, normal))
    {
        return false;
    }

    maxDist = dist * scale;

    for (int a = 0; a < 3; a++)
    {
        dir[a] = -(normal[0] * view_as<float>(data[5 + a]) + normal[1] * view_as<float>(data[8 + a]) + normal[2] * view_as<float>(data[11 + a]));
    }

    return true;
}

// ---------------------------------------------------------------------------------------------------
// Non-solid world surfaces
//
// World faces without collision (displacements with collision disabled, brushes made non-solid) are not
// hit by traces. The plugin keeps the drawable world faces (world model, BSP tree) and the displacement
// triangles and traces the eye ray against them visually. A hit closer than the normal trace is painted
// with a "World Decal" like any world surface, so redrawn and loaded paints need nothing extra.
// ---------------------------------------------------------------------------------------------------

#define VW_SKIP_SURF_FLAGS  0x03CE   // sky2d, sky, warp, trigger, nodraw, hint, skip

ArrayList g_hVWPlanes;       // nx, ny, nz, dist
ArrayList g_hVWNodes;        // planenum, child 0, child 1
ArrayList g_hVWLeafs;        // first leaf face, leaf face count
ArrayList g_hVWLeafFaces;    // face index
ArrayList g_hVWFaces;        // per face: nx, ny, nz, dist (facing out), first vertex, vertex count (0 = skip)
ArrayList g_hVWFaceVerts;    // x, y, z
ArrayList g_hVWDispBounds;   // mins, maxs, first triangle, triangle count
ArrayList g_hVWDispTris;     // v0, v1, v2, normal

float     gF_VWStart[3];
float     gF_VWDir[3];
float     gF_VWBest;

void FreeVisualWorld()
{
    delete g_hVWPlanes;
    delete g_hVWNodes;
    delete g_hVWLeafs;
    delete g_hVWLeafFaces;
    delete g_hVWFaces;
    delete g_hVWFaceVerts;
    delete g_hVWDispBounds;
    delete g_hVWDispTris;
}

stock bool VWLump(File bsp, int lump, int &ofs, int &len, int &version)
{
    bsp.Seek(8 + 16 * lump, SEEK_SET);
    bsp.ReadInt32(ofs);
    bsp.ReadInt32(len);
    bsp.ReadInt32(version);
    return len > 0;
}

void LoadVisualWorld()
{
    FreeVisualWorld();

    File bsp = OpenMapBsp();
    if (bsp == null)
    {
        return;
    }

    int ident, ofs, len, ver;
    bsp.ReadInt32(ident);

    if (ident != 0x50534256)
    {
        delete bsp;
        return;
    }

    // planes (1)
    VWLump(bsp, 1, ofs, len, ver);
    g_hVWPlanes = new ArrayList(4);
    bsp.Seek(ofs, SEEK_SET);

    for (int i = 0; i < len / 20; i++)
    {
        float normal[3], plane[4];
        int   raw, type;
        ReadFloat3(bsp, normal);
        bsp.ReadInt32(raw);
        bsp.ReadInt32(type);
        plane[0] = normal[0];
        plane[1] = normal[1];
        plane[2] = normal[2];
        plane[3] = view_as<float>(raw);
        g_hVWPlanes.PushArray(plane);
    }

    // vertices (3), edges (12), surfedges (13)
    ArrayList verts = new ArrayList(3);
    VWLump(bsp, 3, ofs, len, ver);
    bsp.Seek(ofs, SEEK_SET);

    for (int i = 0; i < len / 12; i++)
    {
        float v[3];
        ReadFloat3(bsp, v);
        verts.PushArray(v);
    }

    ArrayList edges = new ArrayList(2);
    VWLump(bsp, 12, ofs, len, ver);
    bsp.Seek(ofs, SEEK_SET);

    for (int i = 0; i < len / 4; i++)
    {
        int e[2];
        bsp.ReadUint16(e[0]);
        bsp.ReadUint16(e[1]);
        edges.PushArray(e);
    }

    ArrayList surfedges = new ArrayList();
    VWLump(bsp, 13, ofs, len, ver);
    bsp.Seek(ofs, SEEK_SET);

    for (int i = 0; i < len / 4; i++)
    {
        int se;
        bsp.ReadInt32(se);
        surfedges.Push(se);
    }

    // texinfo flags (6)
    ArrayList texflags = new ArrayList();
    VWLump(bsp, 6, ofs, len, ver);

    for (int i = 0; i < len / 72; i++)
    {
        int flags;
        bsp.Seek(ofs + 72 * i + 64, SEEK_SET);
        bsp.ReadInt32(flags);
        texflags.Push(flags);
    }

    // world model faces (14)
    int worldFirst = 0, worldCount = 0;
    if (VWLump(bsp, 14, ofs, len, ver))
    {
        bsp.Seek(ofs + 40, SEEK_SET);
        bsp.ReadInt32(worldFirst);
        bsp.ReadInt32(worldCount);
    }

    // faces (7): drawable world faces as polygons, displacement base faces kept for the corners
    VWLump(bsp, 7, ofs, len, ver);
    int faceCount = len / 56;
    int faceOfs   = ofs;

    g_hVWFaces     = new ArrayList(6);
    g_hVWFaceVerts = new ArrayList(3);

    for (int i = 0; i < faceCount; i++)
    {
        int planenum, side, firstedge, numedges, texinfo, dispinfo;
        bsp.Seek(faceOfs + 56 * i, SEEK_SET);
        bsp.ReadUint16(planenum);
        bsp.ReadUint8(side);
        bsp.Seek(faceOfs + 56 * i + 4, SEEK_SET);
        bsp.ReadInt32(firstedge);
        bsp.ReadInt16(numedges);
        bsp.ReadInt16(texinfo);
        bsp.ReadInt16(dispinfo);

        float face[6];
        bool  draw = (i >= worldFirst && i < worldFirst + worldCount && dispinfo == -1 && texinfo >= 0 &&
                      texinfo < texflags.Length && !(texflags.Get(texinfo) & VW_SKIP_SURF_FLAGS) &&
                      planenum < g_hVWPlanes.Length && numedges >= 3);

        if (draw)
        {
            float plane[4];
            g_hVWPlanes.GetArray(planenum, plane);

            float sign = side ? -1.0 : 1.0;
            face[0]    = plane[0] * sign;
            face[1]    = plane[1] * sign;
            face[2]    = plane[2] * sign;
            face[3]    = plane[3] * sign;
            face[4]    = float(g_hVWFaceVerts.Length);
            face[5]    = float(numedges);

            for (int k = firstedge; k < firstedge + numedges; k++)
            {
                int se = surfedges.Get(k), e[2];
                float v[3];
                edges.GetArray(se >= 0 ? se : -se, e);
                verts.GetArray(se >= 0 ? e[0] : e[1], v);
                g_hVWFaceVerts.PushArray(v);
            }
        }

        g_hVWFaces.PushArray(face);
    }

    // BSP tree: nodes (5), leafs (10), leaf faces (16)
    g_hVWNodes = new ArrayList(3);
    VWLump(bsp, 5, ofs, len, ver);

    for (int i = 0; i < len / 32; i++)
    {
        int node[3];
        bsp.Seek(ofs + 32 * i, SEEK_SET);
        bsp.ReadInt32(node[0]);
        bsp.ReadInt32(node[1]);
        bsp.ReadInt32(node[2]);
        g_hVWNodes.PushArray(node);
    }

    g_hVWLeafs = new ArrayList(2);
    VWLump(bsp, 10, ofs, len, ver);
    int leafSize = (ver == 0) ? 56 : 32;

    for (int i = 0; i < len / leafSize; i++)
    {
        int leaf[2];
        bsp.Seek(ofs + leafSize * i + 20, SEEK_SET);
        bsp.ReadUint16(leaf[0]);
        bsp.ReadUint16(leaf[1]);
        g_hVWLeafs.PushArray(leaf);
    }

    g_hVWLeafFaces = new ArrayList();
    VWLump(bsp, 16, ofs, len, ver);
    bsp.Seek(ofs, SEEK_SET);

    for (int i = 0; i < len / 2; i++)
    {
        int face;
        bsp.ReadUint16(face);
        g_hVWLeafFaces.Push(face);
    }

    // displacements: info (26), vertices (33)
    g_hVWDispBounds = new ArrayList(8);
    g_hVWDispTris   = new ArrayList(NS_TRI_BLOCK);

    int dispOfs, dispLen, vertOfs, vertLen;
    VWLump(bsp, 26, dispOfs, dispLen, ver);
    VWLump(bsp, 33, vertOfs, vertLen, ver);

    for (int i = 0; i < dispLen / 176; i++)
    {
        float start[3];
        int   vertStart, power, mapFace;
        bsp.Seek(dispOfs + 176 * i, SEEK_SET);
        ReadFloat3(bsp, start);
        bsp.ReadInt32(vertStart);
        bsp.Seek(dispOfs + 176 * i + 20, SEEK_SET);
        bsp.ReadInt32(power);
        bsp.Seek(dispOfs + 176 * i + 36, SEEK_SET);
        bsp.ReadUint16(mapFace);

        if (power < 2 || power > 4 || mapFace >= faceCount)
        {
            continue;
        }

        // base face corners, rotated so that corner 0 is the start position
        int planenum, side, firstedge, numedges, texinfo;
        bsp.Seek(faceOfs + 56 * mapFace, SEEK_SET);
        bsp.ReadUint16(planenum);
        bsp.ReadUint8(side);
        bsp.Seek(faceOfs + 56 * mapFace + 4, SEEK_SET);
        bsp.ReadInt32(firstedge);
        bsp.ReadInt16(numedges);
        bsp.ReadInt16(texinfo);

        if (numedges != 4 || (texinfo >= 0 && texinfo < texflags.Length && (texflags.Get(texinfo) & VW_SKIP_SURF_FLAGS)))
        {
            continue;
        }

        float corner[4][3];
        int   first = 0;
        float bestDist = -1.0;

        for (int k = 0; k < 4; k++)
        {
            int se = surfedges.Get(firstedge + k), e[2];
            edges.GetArray(se >= 0 ? se : -se, e);
            verts.GetArray(se >= 0 ? e[0] : e[1], corner[k]);

            float dist = GetVectorDistance(corner[k], start, true);
            if (bestDist < 0.0 || dist < bestDist)
            {
                bestDist = dist;
                first    = k;
            }
        }

        float c[4][3];
        for (int k = 0; k < 4; k++)
        {
            for (int a = 0; a < 3; a++)
            {
                c[k][a] = corner[(first + k) % 4][a];
            }
        }

        float plane[4], faceNormal[3];
        g_hVWPlanes.GetArray(planenum, plane);
        for (int a = 0; a < 3; a++)
        {
            faceNormal[a] = side ? -plane[a] : plane[a];
        }

        // displaced grid: row i along corner 0 -> 3, column j along corner 0 -> 1
        int n = (1 << power) + 1;
        ArrayList grid = new ArrayList(3);
        bsp.Seek(vertOfs + 20 * vertStart, SEEK_SET);

        for (int row = 0; row < n; row++)
        {
            float e0[3], e1[3];
            for (int a = 0; a < 3; a++)
            {
                e0[a] = c[0][a] + (c[3][a] - c[0][a]) * row / (n - 1);
                e1[a] = c[1][a] + (c[2][a] - c[1][a]) * row / (n - 1);
            }

            for (int col = 0; col < n; col++)
            {
                float vec[3], p[3];
                int   raw;
                ReadFloat3(bsp, vec);
                bsp.ReadInt32(raw);
                float dist = view_as<float>(raw);
                bsp.ReadInt32(raw);

                for (int a = 0; a < 3; a++)
                {
                    p[a] = e0[a] + (e1[a] - e0[a]) * col / (n - 1) + vec[a] * dist;
                }

                grid.PushArray(p);
            }
        }

        float bounds[8];
        for (int a = 0; a < 3; a++)
        {
            bounds[a]     = 999999.0;
            bounds[3 + a] = -999999.0;
        }

        bounds[6] = float(g_hVWDispTris.Length);

        for (int row = 0; row < n - 1; row++)
        {
            for (int col = 0; col < n - 1; col++)
            {
                AddDispTriangle(grid, faceNormal, row * n + col, row * n + col + 1, (row + 1) * n + col + 1, bounds);
                AddDispTriangle(grid, faceNormal, row * n + col, (row + 1) * n + col + 1, (row + 1) * n + col, bounds);
            }
        }

        bounds[7] = float(g_hVWDispTris.Length) - bounds[6];

        for (int a = 0; a < 3; a++)
        {
            bounds[a]     -= 1.0;
            bounds[3 + a] += 1.0;
        }

        g_hVWDispBounds.PushArray(bounds);
        delete grid;
    }

    delete verts;
    delete edges;
    delete surfedges;
    delete texflags;
    delete bsp;
}

void AddDispTriangle(ArrayList grid, const float faceNormal[3], int i0, int i1, int i2, float bounds[8])
{
    float tri[NS_TRI_BLOCK], p0[3], p1[3], p2[3];
    grid.GetArray(i0, p0);
    grid.GetArray(i1, p1);
    grid.GetArray(i2, p2);

    float e1[3], e2[3], normal[3];
    SubtractVectors(p1, p0, e1);
    SubtractVectors(p2, p0, e2);
    GetVectorCrossProduct(e1, e2, normal);

    if (NormalizeVector(normal, normal) < 0.000001)
    {
        return;
    }

    if (GetVectorDotProduct(normal, faceNormal) < 0.0)    // face the same way as the base face
    {
        NegateVector(normal);

        for (int a = 0; a < 3; a++)
        {
            float tmp = p1[a];
            p1[a]     = p2[a];
            p2[a]     = tmp;
        }
    }

    for (int a = 0; a < 3; a++)
    {
        tri[a]     = p0[a];
        tri[3 + a] = p1[a];
        tri[6 + a] = p2[a];
        tri[9 + a] = normal[a];

        float lo = p0[a] < p1[a] ? p0[a] : p1[a];
        lo       = lo < p2[a] ? lo : p2[a];
        float hi = p0[a] > p1[a] ? p0[a] : p1[a];
        hi       = hi > p2[a] ? hi : p2[a];

        if (lo < bounds[a]) bounds[a] = lo;
        if (hi > bounds[3 + a]) bounds[3 + a] = hi;
    }

    g_hVWDispTris.PushArray(tri);
}

// Visual trace against the world faces and displacements; pos is replaced when something is hit closer than
// maxDist. Only surfaces facing the ray count.
stock bool TraceVisualWorld(const float start[3], const float dir[3], float maxDist, float pos[3])
{
    if (g_hVWNodes == null || g_hVWNodes.Length == 0)
    {
        return false;
    }

    gF_VWBest = maxDist;
    for (int a = 0; a < 3; a++)
    {
        gF_VWStart[a] = start[a];
        gF_VWDir[a]   = dir[a];
    }

    TraceVWNode(0, 0.0, maxDist);
    TraceVWDisps();

    if (gF_VWBest >= maxDist)
    {
        return false;
    }

    for (int a = 0; a < 3; a++)
    {
        pos[a] = start[a] + dir[a] * gF_VWBest;
    }

    return true;
}

void TraceVWNode(int node, float t0, float t1)
{
    if (t0 > gF_VWBest)
    {
        return;
    }

    if (node < 0)
    {
        TraceVWLeaf(-1 - node);
        return;
    }

    if (node >= g_hVWNodes.Length)
    {
        return;
    }

    int   data[3];
    float plane[4];
    g_hVWNodes.GetArray(node, data);

    if (data[0] < 0 || data[0] >= g_hVWPlanes.Length)
    {
        return;
    }

    g_hVWPlanes.GetArray(data[0], plane);

    float d0 = (gF_VWStart[0] + gF_VWDir[0] * t0) * plane[0] + (gF_VWStart[1] + gF_VWDir[1] * t0) * plane[1] + (gF_VWStart[2] + gF_VWDir[2] * t0) * plane[2] - plane[3];
    float d1 = (gF_VWStart[0] + gF_VWDir[0] * t1) * plane[0] + (gF_VWStart[1] + gF_VWDir[1] * t1) * plane[1] + (gF_VWStart[2] + gF_VWDir[2] * t1) * plane[2] - plane[3];

    if (d0 >= 0.0 && d1 >= 0.0)
    {
        TraceVWNode(data[1], t0, t1);
    }
    else if (d0 < 0.0 && d1 < 0.0)
    {
        TraceVWNode(data[2], t0, t1);
    }
    else
    {
        float tm   = t0 + (t1 - t0) * d0 / (d0 - d1);
        int   near = d0 >= 0.0 ? data[1] : data[2];
        int   far  = d0 >= 0.0 ? data[2] : data[1];

        TraceVWNode(near, t0, tm);
        TraceVWNode(far, tm, t1);
    }
}

void TraceVWLeaf(int leaf)
{
    if (leaf < 0 || leaf >= g_hVWLeafs.Length)
    {
        return;
    }

    int data[2];
    g_hVWLeafs.GetArray(leaf, data);

    for (int k = data[0]; k < data[0] + data[1] && k < g_hVWLeafFaces.Length; k++)
    {
        int face = g_hVWLeafFaces.Get(k);
        if (face >= g_hVWFaces.Length)
        {
            continue;
        }

        float info[6];
        g_hVWFaces.GetArray(face, info);

        int count = RoundToFloor(info[5]);
        if (count < 3)
        {
            continue;
        }

        float den = info[0] * gF_VWDir[0] + info[1] * gF_VWDir[1] + info[2] * gF_VWDir[2];
        if (den >= -0.000001)
        {
            continue;    // back-facing or parallel
        }

        float t = (info[3] - (info[0] * gF_VWStart[0] + info[1] * gF_VWStart[1] + info[2] * gF_VWStart[2])) / den;
        if (t <= 0.0 || t >= gF_VWBest)
        {
            continue;
        }

        float p[3];
        for (int a = 0; a < 3; a++)
        {
            p[a] = gF_VWStart[a] + gF_VWDir[a] * t;
        }

        int  first  = RoundToFloor(info[4]);
        bool inside = true;

        for (int i = 0; i < count && inside; i++)
        {
            float va[3], vb[3];
            g_hVWFaceVerts.GetArray(first + i, va);
            g_hVWFaceVerts.GetArray(first + (i + 1) % count, vb);

            float ex = vb[0] - va[0], ey = vb[1] - va[1], ez = vb[2] - va[2];
            float rx = p[0] - va[0], ry = p[1] - va[1], rz = p[2] - va[2];
            float cx = ey * rz - ez * ry, cy = ez * rx - ex * rz, cz = ex * ry - ey * rx;

            inside = (cx * info[0] + cy * info[1] + cz * info[2] >= -0.01);
        }

        if (inside)
        {
            gF_VWBest = t;
        }
    }
}

void TraceVWDisps()
{
    float bounds[8], tri[NS_TRI_BLOCK];

    for (int i = 0; i < g_hVWDispBounds.Length; i++)
    {
        g_hVWDispBounds.GetArray(i, bounds);

        float tNear = 0.0, tFar = gF_VWBest;
        bool  miss  = false;

        for (int a = 0; a < 3 && !miss; a++)
        {
            if (FloatAbs(gF_VWDir[a]) < 0.000001)
            {
                miss = (gF_VWStart[a] < bounds[a] || gF_VWStart[a] > bounds[3 + a]);
                continue;
            }

            float t1 = (bounds[a] - gF_VWStart[a]) / gF_VWDir[a];
            float t2 = (bounds[3 + a] - gF_VWStart[a]) / gF_VWDir[a];

            if (t1 > t2)
            {
                float tmp = t1;
                t1        = t2;
                t2        = tmp;
            }

            if (t1 > tNear) tNear = t1;
            if (t2 < tFar) tFar = t2;

            miss = (tNear > tFar);
        }

        if (miss)
        {
            continue;
        }

        int first = RoundToFloor(bounds[6]), count = RoundToFloor(bounds[7]);

        for (int k = first; k < first + count; k++)
        {
            g_hVWDispTris.GetArray(k, tri);

            if (tri[9] * gF_VWDir[0] + tri[10] * gF_VWDir[1] + tri[11] * gF_VWDir[2] >= 0.0)
            {
                continue;
            }

            float e1x = tri[3] - tri[0], e1y = tri[4] - tri[1], e1z = tri[5] - tri[2];
            float e2x = tri[6] - tri[0], e2y = tri[7] - tri[1], e2z = tri[8] - tri[2];
            float px = gF_VWDir[1] * e2z - gF_VWDir[2] * e2y, py = gF_VWDir[2] * e2x - gF_VWDir[0] * e2z, pz = gF_VWDir[0] * e2y - gF_VWDir[1] * e2x;
            float det = e1x * px + e1y * py + e1z * pz;

            if (FloatAbs(det) < 0.0000001)
            {
                continue;
            }

            float inv = 1.0 / det;
            float tx = gF_VWStart[0] - tri[0], ty = gF_VWStart[1] - tri[1], tz = gF_VWStart[2] - tri[2];
            float u = (tx * px + ty * py + tz * pz) * inv;

            if (u < 0.0 || u > 1.0)
            {
                continue;
            }

            float qx = ty * e1z - tz * e1y, qy = tz * e1x - tx * e1z, qz = tx * e1y - ty * e1x;
            float v = (gF_VWDir[0] * qx + gF_VWDir[1] * qy + gF_VWDir[2] * qz) * inv;

            if (v < 0.0 || u + v > 1.0)
            {
                continue;
            }

            float t = (e2x * qx + e2y * qy + e2z * qz) * inv;

            if (t > 0.0 && t < gF_VWBest)
            {
                gF_VWBest = t;
            }
        }
    }
}

stock void TE_SetupWorldDecal(const float vecOrigin[3], int index)
{
    TE_Start("World Decal");
    TE_WriteVector("m_vecOrigin", vecOrigin);
    TE_WriteNum("m_nIndex", index);
}

stock bool TraceEye(int client, float pos[3])
{
    float vAngles[3], vOrigin[3];
    GetClientEyePosition(client, vOrigin);
    GetClientEyeAngles(client, vAngles);

    TR_TraceRayFilter(vOrigin, vAngles, MASK_SHOT, RayType_Infinite, TraceEntityFilterPlayer);

    if (TR_DidHit())
    {
        TR_GetEndPosition(pos);
        return true;
    }

    return false;
}

stock void CaculatePlaneRotation(float rotation[3])
{
    TR_GetPlaneNormal(null, rotation);

    GetVectorAngles(rotation, rotation);

    rotation[0] -= 270.0;
}

public bool TraceEntityFilterPlayer(int entity, int contentsMask)
{
    return (entity > MaxClients || !entity);
}

stock bool CheckClientAccess(int client)
{
    char sFlag[16];
    gCV_AccessFlag.GetString(sFlag, sizeof(sFlag));

    int flags = ReadFlagString(sFlag);

    if ((GetUserFlagBits(client) & flags) == flags)
    {
        return true;
    }

    return false;
}

stock void GetPingColor(int index, int color[4])
{
    char sExploded[4][8];
    ExplodeString(gS_PingColors[index][1], ";", sExploded, 4, 8);

    for (int i = 0; i < 4; i++)
    {
        color[i] = StringToInt(sExploded[i]);
    }
}

stock void SetClientCookieBool(int client, Handle cookie, bool value)
{
    SetClientCookie(client, cookie, value ? "1" : "0");
}

stock bool GetClientCookieBool(int client, Handle cookie, bool &value)
{
    char buffer[8];
    GetClientCookie(client, cookie, buffer, sizeof(buffer));

    if (buffer[0] == '\0')
    {
        return false;
    }

    value = StringToInt(buffer) != 0;
    return true;
}

stock void SetClientCookieInt(int client, Handle cookie, int value)
{
    char buffer[8];
    IntToString(value, buffer, 8);
    SetClientCookie(client, cookie, buffer);
}

stock bool GetClientCookieInt(int client, Handle cookie, int &value)
{
    char buffer[8];
    GetClientCookie(client, cookie, buffer, sizeof(buffer));
    if (buffer[0] == '\0')
    {
        return false;
    }

    value = StringToInt(buffer);
    return true;
}

stock void AddFilesToDownloadsTable()
{
    char sPath[PLATFORM_MAX_PATH];
    FormatEx(sPath, sizeof(sPath), "sound/%s", PING_SOUND_PATH);

    AddFileToDownloadsTable(sPath);
    AddFileToDownloadsTable("materials/decals/paint/paint_decal.vtf");
    AddFileToDownloadsTable("materials/decals/paint/paint_eraser.vtf");

    char buffer[PLATFORM_MAX_PATH];

    // Add Paint VMTs
    for (int color = 1; color < sizeof(gS_PaintColors); color++)
    {
        for (int size = 0; size < sizeof(gS_PaintSizes); size++)
        {
            Format(buffer, sizeof(buffer), "materials/decals/paint/%s%s.vmt", gS_PaintColors[color][1], gS_PaintSizes[size][1]);
            AddFileToDownloadsTable(buffer);
        }
    }

    // Add Eraser VMTs
    for (int size = 0; size < sizeof(gS_PaintSizes); size++)
    {
        Format(buffer, sizeof(buffer), "materials/decals/paint/paint_eraser%s.vmt", gS_PaintSizes[size][1]);
        AddFileToDownloadsTable(buffer);
    }

    AddFileToDownloadsTable("materials/expert_zone/pingtool/circle_arrow.vtf");
    AddFileToDownloadsTable("materials/expert_zone/pingtool/circle_arrow.vmt");
    AddFileToDownloadsTable("materials/expert_zone/pingtool/circle_point.vtf");
    AddFileToDownloadsTable("materials/expert_zone/pingtool/circle_point.vmt");
    AddFileToDownloadsTable("materials/expert_zone/pingtool/grad.vtf");
    AddFileToDownloadsTable("materials/expert_zone/pingtool/grad.vmt");
    AddFileToDownloadsTable("models/expert_zone/pingtool/pingtool.dx80.vtx");
    AddFileToDownloadsTable("models/expert_zone/pingtool/pingtool.dx90.vtx");
    AddFileToDownloadsTable(PING_MODEL_PATH);
    AddFileToDownloadsTable("models/expert_zone/pingtool/pingtool.sw.vtx");
    AddFileToDownloadsTable("models/expert_zone/pingtool/pingtool.vvd");
    PrecacheModel(PING_MODEL_PATH);
    PrecacheSound(PING_SOUND_PATH);
}

public void Shavit_OnDatabaseLoaded()
{
    GetTimerSQLPrefix(gS_MySQLPrefix, 32);
    gH_SQL = Shavit_GetDatabase(gI_Driver);

    char sQuery[512];
    FormatEx(sQuery, sizeof(sQuery), "CREATE TABLE IF NOT EXISTS `%spaints` (`id` INT PRIMARY KEY AUTO_INCREMENT, `auth` VARCHAR(64) NOT NULL, `map` VARCHAR(128) NOT NULL, `x` FLOAT NOT NULL, `y` FLOAT NOT NULL, `z` FLOAT NOT NULL, `color` INT NOT NULL, `size` INT NOT NULL);", gS_MySQLPrefix);
    gH_SQL.Query(SQL_OnTableCreated, sQuery);
}

public void SQL_OnTableCreated(Database db, DBResultSet results, const char[] error, any data)
{
    if (results == null)
    {
        LogError("Failed to create paints table: %s", error);
    }
}

public Action Command_PaintSave(int client, int args)
{
    if (gH_SQL == null)
    {
        Shavit_PrintToChat(client, "%T", "DatabaseNotConnected", client);
        return Plugin_Handled;
    }

    if (g_hPendingPaints[client] != null)
    {
        Shavit_PrintToChat(client, "%T", "SaveWait", client);
        return Plugin_Handled;
    }

    float fCooldown = gCV_PaintSaveLoadCooldown.FloatValue;
    if (GetEngineTime() - g_fLastSaveLoad[client] < fCooldown)
    {
        Shavit_PrintToChat(client, "%T", "SaveCooldown", client, fCooldown - (GetEngineTime() - g_fLastSaveLoad[client]));
        return Plugin_Handled;
    }

    if (g_hPaintData[client] == null || g_hPaintData[client].Length == 0)
    {
        Shavit_PrintToChat(client, "%T", "NoPaintsToSave", client);
        return Plugin_Handled;
    }

    char sAuth[64];
    if (!GetClientAuthId(client, AuthId_Engine, sAuth, sizeof(sAuth)))
    {
        Shavit_PrintToChat(client, "%T", "SteamIDFail", client);
        return Plugin_Handled;
    }

    char sMap[128];
    GetCurrentMap(sMap, sizeof(sMap));

    char sQuery[512];
    FormatEx(sQuery, sizeof(sQuery), "DELETE FROM `%spaints` WHERE auth = '%s' AND map = '%s';", gS_MySQLPrefix, sAuth, sMap);
    gH_SQL.Query(SQL_OnDeleteBeforeSave, sQuery, GetClientUserId(client));

    g_fLastSaveLoad[client] = GetEngineTime();

    Shavit_PrintToChat(client, "%T", "SavingPaints", client);

    return Plugin_Handled;
}

public void SQL_OnDeleteBeforeSave(Database db, DBResultSet results, const char[] error, any data)
{
    int client = GetClientOfUserId(data);
    if (!client) return;

    if (results == null)
    {
        Shavit_PrintToChat(client, "%T", "SaveFailed", client, error);
        LogError("Save Delete Error: %s", error);
        return;
    }

    char sAuth[64];
    GetClientAuthId(client, AuthId_Engine, sAuth, sizeof(sAuth));
    char sMap[128];
    GetCurrentMap(sMap, sizeof(sMap));

    Transaction txn = new Transaction();
    char        sQuery[512];

    for (int i = 0; i < g_hPaintData[client].Length; i++)
    {
        PaintData pData;
        g_hPaintData[client].GetArray(i, pData, sizeof(pData));

        if (pData.color == -1)
            continue;

        FormatEx(sQuery, sizeof(sQuery), "INSERT INTO `%spaints` (auth, map, x, y, z, color, size) VALUES ('%s', '%s', %.2f, %.2f, %.2f, %d, %d);", gS_MySQLPrefix, sAuth, sMap, pData.x, pData.y, pData.z, pData.color, pData.size);
        txn.AddQuery(sQuery);
    }

    gH_SQL.Execute(txn, SQL_OnSaveComplete, _, GetClientUserId(client));
}

public void SQL_OnSaveComplete(Database db, any data, int numQueries, Handle[] results, any[] queryData)
{
    int client = GetClientOfUserId(data);
    if (client)
    {
        Shavit_PrintToChat(client, "%T", "PaintsSaved", client);
    }
}

public Action Command_PaintLoad(int client, int args)
{
    if (gH_SQL == null)
    {
        Shavit_PrintToChat(client, "%T", "DatabaseNotConnected", client);
        return Plugin_Handled;
    }

    if (g_hPendingPaints[client] != null)
    {
        Shavit_PrintToChat(client, "%T", "LoadWait", client);
        return Plugin_Handled;
    }

    float fCooldown = gCV_PaintSaveLoadCooldown.FloatValue;
    if (GetEngineTime() - g_fLastSaveLoad[client] < fCooldown)
    {
        Shavit_PrintToChat(client, "%T", "LoadCooldown", client, fCooldown - (GetEngineTime() - g_fLastSaveLoad[client]));
        return Plugin_Handled;
    }

    char sAuth[64];
    GetClientAuthId(client, AuthId_Engine, sAuth, sizeof(sAuth));
    char sMap[128];
    GetCurrentMap(sMap, sizeof(sMap));

    char sQuery[512];
    FormatEx(sQuery, sizeof(sQuery), "SELECT x, y, z, color, size FROM `%spaints` WHERE auth = '%s' AND map = '%s';", gS_MySQLPrefix, sAuth, sMap);
    gH_SQL.Query(SQL_OnPaintLoad, sQuery, GetClientUserId(client));

    g_fLastSaveLoad[client] = GetEngineTime();

    return Plugin_Handled;
}

public void SQL_OnPaintLoad(Database db, DBResultSet results, const char[] error, any data)
{
    int client = GetClientOfUserId(data);
    if (!client) return;

    if (results == null)
    {
        LogError("Paint load failed: %s", error);
        Shavit_PrintToChat(client, "%T", "FailedToLoadPaints", client);
        return;
    }

    if (results.RowCount == 0)
    {
        Shavit_PrintToChat(client, "%T", "NoSavedPaints", client);
        return;
    }

    g_hPaintData[client].Clear();
    ClientCommand(client, "r_cleardecals");

    delete g_hPendingPaints[client];
    g_hPendingPaints[client] = new ArrayList(sizeof(PaintData));

    float pos[3];
    int   color;
    int   size;
    int   loadCount = 0;

    while (results.FetchRow())
    {
        pos[0] = results.FetchFloat(0);
        pos[1] = results.FetchFloat(1);
        pos[2] = results.FetchFloat(2);
        color  = results.FetchInt(3);
        size   = results.FetchInt(4);

        if (color == -1)
            continue;

        PaintData pdata;
        pdata.x     = pos[0];
        pdata.y     = pos[1];
        pdata.z     = pos[2];
        pdata.color = color;
        pdata.size  = size;
        g_hPendingPaints[client].PushArray(pdata);
        loadCount++;
    }

    if (loadCount == 0)
    {
        Shavit_PrintToChat(client, "%T", "NoPaintsToLoad", client);
        delete g_hPendingPaints[client];
        g_hPendingPaints[client] = null;
        return;
    }

    g_iPaintLoadOffset[client] = 0;
    Shavit_PrintToChat(client, "%T", "LoadingPaints", client, loadCount);
    RequestFrame(Frame_LoadPaintBatch, GetClientSerial(client));
}

public void Frame_LoadPaintBatch(int serial)
{
    int client = GetClientFromSerial(serial);

    if (!client || g_hPendingPaints[client] == null)
        return;

    int batchSize = 256;
    int start     = g_iPaintLoadOffset[client];
    int end       = start + batchSize;
    int total     = g_hPendingPaints[client].Length;

    if (end > total)
        end = total;

    for (int i = start; i < end; i++)
    {
        PaintData pdata;
        g_hPendingPaints[client].GetArray(i, pdata, sizeof(pdata));

        float pos[3];
        pos[0] = pdata.x;
        pos[1] = pdata.y;
        pos[2] = pdata.z;

        AddPaint(client, pos, pdata.color, pdata.size);
    }

    g_iPaintLoadOffset[client] = end;

    if (end < total)
    {
        RequestFrame(Frame_LoadPaintBatch, serial);
    }
    else
    {
        Shavit_PrintToChat(client, "%T", "LoadedPaints", client, total);
        delete g_hPendingPaints[client];
        g_hPendingPaints[client]   = null;
        g_iPaintLoadOffset[client] = 0;
    }
}

public Action Command_PaintDelete(int client, int args)
{
    if (gH_SQL == null) return Plugin_Handled;

    char sAuth[64];
    GetClientAuthId(client, AuthId_Engine, sAuth, sizeof(sAuth));
    char sMap[128];
    GetCurrentMap(sMap, sizeof(sMap));

    char sQuery[512];
    FormatEx(sQuery, sizeof(sQuery), "DELETE FROM `%spaints` WHERE auth = '%s' AND map = '%s';", gS_MySQLPrefix, sAuth, sMap);
    gH_SQL.Query(SQL_OnDeleteComplete, sQuery, GetClientUserId(client));

    g_hPaintData[client].Clear();
    ClientCommand(client, "r_cleardecals");

    return Plugin_Handled;
}

public void SQL_OnDeleteComplete(Database db, DBResultSet results, const char[] error, any data)
{
    int client = GetClientOfUserId(data);
    if (client) Shavit_PrintToChat(client, "%T", "PaintsDeleted", client);
}

void OpenConfirmMenu(int client, int action)
{
    g_iConfirmAction[client] = action;
    Menu menu                = new Menu(Confirm_MenuHandler);
    menu.SetTitle("%T\n ", "ConfirmAction", client);

    char sMenuItem[64];

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T", "ConfirmYes", client);
    menu.AddItem("yes", sMenuItem);

    FormatEx(sMenuItem, sizeof(sMenuItem), "%T", "ConfirmNo", client);
    menu.AddItem("no", sMenuItem);

    menu.ExitBackButton = true;
    menu.Display(client, MENU_TIME_FOREVER);
}

public int Confirm_MenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_Select)
    {
        char sInfo[16];
        menu.GetItem(param2, sInfo, sizeof(sInfo));

        if (StrEqual(sInfo, "yes"))
        {
            if (g_iConfirmAction[param1] == 0)
            {
                g_hPaintData[param1].Clear();
                ClientCommand(param1, "r_cleardecals");
                Shavit_PrintToChat(param1, "%T", "PaintCleared", param1);
                OpenPaintMenu(param1);
            }
            else if (g_iConfirmAction[param1] == 1)
            {
                Command_PaintDelete(param1, 0);
                OpenPaintMenu(param1);
            }
        }
        else if (StrEqual(sInfo, "no"))
        {
            OpenPaintMenu(param1);
        }
    }
    else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
    {
        OpenPaintMenu(param1);
    }
    else if (action == MenuAction_End)
    {
        delete menu;
    }

    return 0;
}