#include <bee/lua/module.h>

extern "C" int luaopen_lpeglabel (lua_State *L);
static ::bee::lua::callfunc _init(::bee::lua::register_module, "lpeglabel", luaopen_lpeglabel);

extern "C" int luaopen_luals_native(lua_State *L);
static ::bee::lua::callfunc _init_native(::bee::lua::register_module, "luals.native", luaopen_luals_native);

#ifdef CODE_FORMAT
extern "C" int luaopen_code_format(lua_State *L);
static ::bee::lua::callfunc _init_code_format(::bee::lua::register_module, "code_format",
                                  luaopen_code_format);
#endif
