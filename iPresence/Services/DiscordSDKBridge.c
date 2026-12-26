#include "DiscordSDKBridge.h"
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wstrict-prototypes"
#include <discord_partner_sdk/cdiscord.h>
#pragma clang diagnostic pop
#include <stdlib.h>
#include <string.h>

static Discord_Client g_client = {0};
static bool g_initialized = false;

static Discord_String make_discord_string(const char* cstr) {
    Discord_String ds;
    if (!cstr) {
        ds.ptr = NULL;
        ds.size = 0;
        return ds;
    }
    ds.ptr = (uint8_t*)cstr;
    ds.size = strlen(cstr);
    return ds;
}

static void noop_update_token_cb(Discord_ClientResult* result, void* userData) {
    (void)userData;
    if (result) {
        Discord_ClientResult_Drop(result);
    }
}

static void noop_update_presence_cb(Discord_ClientResult* result, void* userData) {
    (void)userData;
    if (result) {
        Discord_ClientResult_Drop(result);
    }
}

void ipr_discord_init(uint64_t app_id, const char* access_token) {
    if (!g_initialized) {
        Discord_Client_Init(&g_client);
        g_initialized = true;
    }

    Discord_Client_SetApplicationId(&g_client, app_id);

    if (access_token && strlen(access_token) > 0) {
        Discord_String token = make_discord_string(access_token);
        Discord_Client_UpdateToken(
            &g_client,
            Discord_AuthorizationTokenType_Bearer,
            token,
            noop_update_token_cb,
            NULL,
            NULL
        );
    }
}

void ipr_discord_connect(void) {
    if (!g_initialized) {
        return;
    }
    Discord_Client_Connect(&g_client);
}

void ipr_discord_disconnect(void) {
    if (!g_initialized) {
        return;
    }
    Discord_Client_ClearRichPresence(&g_client);
    Discord_Client_Disconnect(&g_client);
}

void ipr_discord_run_callbacks(void) {
    if (!g_initialized) {
        return;
    }
    Discord_RunCallbacks();
}

int ipr_discord_get_status(void) {
    if (!g_initialized) {
        return (int)Discord_Client_Status_Disconnected;
    }
    return (int)Discord_Client_GetStatus(&g_client);
}

bool ipr_discord_is_ready(void) {
    return ipr_discord_get_status() == (int)Discord_Client_Status_Ready;
}

void ipr_discord_update_presence(
    const char* name,
    const char* title,
    const char* state,
    const char* large_image_url,
    const char* large_text,
    uint64_t start_ms,
    uint64_t end_ms
) {
    if (!g_initialized) {
        return;
    }

    Discord_Activity activity;
    Discord_Activity_Init(&activity);

    // Listening activity type (2) so Discord renders "Listening to ..."
    Discord_Activity_SetType(&activity, Discord_ActivityTypes_Listening);

    Discord_StatusDisplayTypes displayType = Discord_StatusDisplayTypes_Details;
    Discord_Activity_SetStatusDisplayType(&activity, &displayType);

    const char* resolvedName = (name && strlen(name) > 0) ? name : "Apple Music";
    Discord_Activity_SetName(&activity, make_discord_string(resolvedName));

    if (title && strlen(title) > 0) {
        Discord_String details = make_discord_string(title);
        Discord_Activity_SetDetails(&activity, &details);
    }

    if (state && strlen(state) > 0) {
        Discord_String stateStr = make_discord_string(state);
        Discord_Activity_SetState(&activity, &stateStr);
    }

    if ((large_image_url && strlen(large_image_url) > 0) || (large_text && strlen(large_text) > 0)) {
        Discord_ActivityAssets assets;
        Discord_ActivityAssets_Init(&assets);
        if (large_image_url && strlen(large_image_url) > 0) {
            Discord_String imgStr = make_discord_string(large_image_url);
            Discord_ActivityAssets_SetLargeImage(&assets, &imgStr);
        }
        if (large_text && strlen(large_text) > 0) {
            Discord_String textStr = make_discord_string(large_text);
            Discord_ActivityAssets_SetLargeText(&assets, &textStr);
        }
        Discord_Activity_SetAssets(&activity, &assets);
        Discord_ActivityAssets_Drop(&assets);
    }

    if (start_ms > 0 || end_ms > 0) {
        Discord_ActivityTimestamps timestamps;
        Discord_ActivityTimestamps_Init(&timestamps);
        if (start_ms > 0) {
            Discord_ActivityTimestamps_SetStart(&timestamps, start_ms);
        }
        if (end_ms > 0) {
            Discord_ActivityTimestamps_SetEnd(&timestamps, end_ms);
        }
        Discord_Activity_SetTimestamps(&activity, &timestamps);
        Discord_ActivityTimestamps_Drop(&timestamps);
    }

    Discord_Client_UpdateRichPresence(
        &g_client,
        &activity,
        noop_update_presence_cb,
        NULL,
        NULL
    );

    Discord_Activity_Drop(&activity);
}

void ipr_discord_clear_presence(void) {
    if (!g_initialized) {
        return;
    }
    Discord_Client_ClearRichPresence(&g_client);
}

void ipr_discord_shutdown(void) {
    if (!g_initialized) {
        return;
    }
    Discord_Client_ClearRichPresence(&g_client);
    Discord_Client_Disconnect(&g_client);
    Discord_Client_Drop(&g_client);
    g_initialized = false;
}