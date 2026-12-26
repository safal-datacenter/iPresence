#ifndef DISCORD_SDK_BRIDGE_H
#define DISCORD_SDK_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Initializes the Discord Social SDK client with your Application ID and OAuth2 Bearer token.
void ipr_discord_init(uint64_t app_id, const char* access_token);

/// Starts connecting to Discord using the configured OAuth2 Bearer token.
void ipr_discord_connect(void);

/// Disconnects the Discord Social SDK client cleanly.
void ipr_discord_disconnect(void);

/// Pumps Discord Social SDK callbacks. Call regularly on the main thread while active.
void ipr_discord_run_callbacks(void);

/// Returns the current Discord_Client_Status enum value as an integer.
int ipr_discord_get_status(void);

/// Returns true when the Discord Social SDK client status is Ready (3).
bool ipr_discord_is_ready(void);

/// Publishes a native Listening Rich Presence activity card.
void ipr_discord_update_presence(
    const char* name,
    const char* title,
    const char* state,
    const char* large_image_url,
    const char* large_text,
    uint64_t start_ms,
    uint64_t end_ms
);

/// Clears the current Rich Presence activity.
void ipr_discord_clear_presence(void);

/// Tears down and releases the Discord Social SDK client.
void ipr_discord_shutdown(void);

#ifdef __cplusplus
}
#endif

#endif /* DISCORD_SDK_BRIDGE_H */