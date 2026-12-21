#include <algorithm>
#include <cstdlib>
#include <string_view>
#include <vector>
#include <yyjson.h>
extern "C" {
#include <lua.h>
}

namespace {
constexpr int maxDepth = 64;

struct Member {
    yyjson_mut_val* key;
    yyjson_mut_val* value;

    std::string_view name() const {
        return { yyjson_mut_get_str(key), yyjson_mut_get_len(key) };
    }
};

struct Encoder {
    lua_State* L;
    yyjson_mut_doc* doc;
    std::vector<Member> members;

    yyjson_mut_val* string(int index) {
        size_t size;
        const char* text = lua_tolstring(L, index, &size);
        return yyjson_mut_strn(doc, text, size);
    }

    yyjson_mut_val* value(int index, int depth) {
        switch (lua_type(L, index)) {
        case LUA_TNIL:
            return yyjson_mut_null(doc);
        case LUA_TBOOLEAN:
            return yyjson_mut_bool(doc, lua_toboolean(L, index) != 0);
        case LUA_TNUMBER:
            if (lua_isinteger(L, index)) {
                return yyjson_mut_sint(doc, lua_tointeger(L, index));
            }
            return yyjson_mut_real(doc, lua_tonumber(L, index));
        case LUA_TSTRING:
            return string(index);
        case LUA_TTABLE:
            return depth < maxDepth ? table(index, depth + 1) : nullptr;
        case LUA_TLIGHTUSERDATA:
            return lua_rawequal(L, index, 2) ? yyjson_mut_null(doc) : nullptr;
        default:
            return nullptr;
        }
    }

    yyjson_mut_val* table(int index, int depth) {
        bool object = false;
        if (lua_getmetatable(L, index)) {
            object = lua_rawequal(L, -1, 3);
            lua_pop(L, 1);
            if (!object) return nullptr;
        }
        lua_pushnil(L);
        if (!lua_next(L, index)) {
            return object ? yyjson_mut_obj(doc) : yyjson_mut_arr(doc);
        }
        if (lua_isinteger(L, -2)) {
            auto* array = yyjson_mut_arr(doc);
            if (!array) return nullptr;
            lua_Integer next = 1;
            do {
                if (!lua_isinteger(L, -2) || lua_tointeger(L, -2) != next++) return nullptr;
                auto* item = value(lua_gettop(L), depth);
                if (!item || !yyjson_mut_arr_append(array, item)) return nullptr;
                lua_pop(L, 1);
            } while (lua_next(L, index));
            return array;
        }
        const size_t start = members.size();
        do {
            if (lua_type(L, -2) != LUA_TSTRING) return nullptr;
            auto* key = string(-2);
            auto* item = value(lua_gettop(L), depth);
            if (!key || !item) return nullptr;
            members.push_back({ key, item });
            lua_pop(L, 1);
        } while (lua_next(L, index));
        auto* result = yyjson_mut_obj(doc);
        if (!result) return nullptr;
        auto first = members.begin() + start;
        std::sort(first, members.end(), [](const Member& a, const Member& b) {
            return a.name() < b.name();
        });
        for (; first != members.end(); ++first) {
            if (!yyjson_mut_obj_add(result, first->key, first->value)) return nullptr;
        }
        members.resize(start);
        return result;
    }
};
}

int encodeJSON(lua_State* L) {
    if (lua_gettop(L) != 3 || !lua_checkstack(L, maxDepth * 2 + 4)) return 0;
    auto* doc = yyjson_mut_doc_new(nullptr);
    if (!doc) return 0;
    size_t length = 0;
    char* text = nullptr;
    if (auto* root = Encoder{ L, doc, {} }.value(1, 0)) {
        yyjson_mut_doc_set_root(doc, root);
        text = yyjson_mut_write(doc, YYJSON_WRITE_LOWERCASE_HEX, &length);
    }
    yyjson_mut_doc_free(doc);
    if (!text) return 0;
    lua_pushlstring(L, text, length);
    std::free(text);
    return 1;
}
