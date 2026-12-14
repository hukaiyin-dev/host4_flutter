#import <UIKit/UIKit.h>
#include <stdbool.h>
#include <stdint.h>

UIView *ra_embed_start(const char *core, const char *rom, const char *config, NSData *sram);
void ra_embed_stop(void);
void ra_embed_set_button(unsigned port, unsigned id, bool down);
void ra_embed_set_axis(unsigned port, unsigned stick, int16_t x, int16_t y);
double ra_embed_aspect_ratio(void);
void ra_embed_set_pointer(UIView *source, CGPoint location, bool pressed);
void ra_embed_pause(void);
void ra_embed_resume(void);
void ra_embed_reset(void);
void ra_embed_set_rate(double rate);
NSData *ra_embed_save_state(void);
BOOL ra_embed_load_state(NSData *state);
NSData *ra_embed_save_sram(void);
