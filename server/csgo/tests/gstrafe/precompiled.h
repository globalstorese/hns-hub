#pragma once
#include <cstring>
#include <cstdio>
#include <cstdlib>
#include <cmath>
#include <algorithm>
#include <strings.h>
#include <cassert>
#include <ctype.h>
#include <cstdint>
#define BIT(n) (1<<(n))
#define IS_NAN(x) std::isnan(x)

typedef unsigned char byte; typedef int BOOL; typedef int qboolean; typedef float vec_t; typedef float vec3_t[3]; typedef int int32; typedef short int16; typedef unsigned short uint16; typedef unsigned int uint32;
#ifndef TRUE
#define TRUE 1
#define FALSE 0
#endif
#define NOXREF
#define EXT_FUNC
#define __API_HOOK(x) x
#define LINK_HOOK_VOID_CHAIN(...)
#define LINK_HOOK_VOID_CHAIN2(...)
#define LINK_HOOK_CHAIN(...)
#define LINK_HOOK_CHAIN2(...)
#define DbgAssert(x)
#define Q_strlcpy(a,b,...) strcpy(a,b)
#define Q_strcpy_s(a,b) strcpy(a,b)
#define Q_strcpy strcpy
#define Q_strcat strcat
#define Q_strcmp strcmp
#define Q_strlen strlen
#define Q_strstr strstr
#define Q_strncpy strncpy
#define Q_stricmp strcasecmp
#define Q_strnicmp strncasecmp
#define Q_memset memset
#define Q_memcpy memcpy
#define Q_snprintf snprintf
#define Q_sprintf sprintf
#define Q_isspace isspace
#define Q_atoi atoi
#define Q_atof atof
#define Q_min std::min
#define Q_max std::max
#define Q_abs std::abs
#define Q_fabs std::fabs
#define Q_sqrt std::sqrt
#define Q_sin std::sin
#define Q_cos std::cos
#define Q_acos std::acos
#define Q_atan2 std::atan2
#define Q_floor std::floor
#define Q_ceil std::ceil
#define Q_pow std::pow
#define M_PI_F 3.14159265f
#ifndef MAX_CLIENTS
#define MAX_CLIENTS 32
#endif
#include "const.h"
#include "mathlib.h"
#include "usercmd.h"
#include "pm_defs.h"
#include "pm_movevars.h"
#include "pm_materials.h"
#include "pm_shared.h"
#include "pm_math.h"
#include "in_buttons.h"

#define DotProduct(a,b) ((a)[0]*(b)[0]+(a)[1]*(b)[1]+(a)[2]*(b)[2])
#define CONTENTS_TRANSLUCENT -15
#define CONTENTS_CURRENT_0 -9
#define CONTENTS_CURRENT_DOWN -14
#define ARRAYSIZE(p) (sizeof(p)/sizeof(p[0]))
const int HalfHumanHeight=36;
typedef struct hull_s { void *a; int firstclipnode; int l; vec3_t mins, maxs; } hull_t; typedef enum { mod_bad=-1, mod_brush, mod_sprite, mod_alias, mod_studio } modtype_t;
