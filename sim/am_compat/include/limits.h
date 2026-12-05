/* 最小 limits.h：riscv64-elf-gcc 未附带 newlib，裸机编译时 GCC 自己的
 * limits.h 会 include_next 找一个不存在的 libc 版本。这里提供标准值，
 * 通过 -I 放在 GCC 系统目录之前即可（见 Makefile 的 am-hello 目标）。 */
#ifndef _AM_COMPAT_LIMITS_H
#define _AM_COMPAT_LIMITS_H
#define CHAR_BIT   __CHAR_BIT__   /* 与 klib int64.c 里的定义一致，避免重定义告警 */
#define SCHAR_MIN  (-128)
#define SCHAR_MAX  127
#define UCHAR_MAX  255
#define CHAR_MIN   SCHAR_MIN
#define CHAR_MAX   SCHAR_MAX
#define SHRT_MIN   (-32768)
#define SHRT_MAX   32767
#define USHRT_MAX  65535
#define INT_MIN    (-2147483647 - 1)
#define INT_MAX    2147483647
#define UINT_MAX   4294967295U
#define LONG_MIN   (-2147483647L - 1L)
#define LONG_MAX   2147483647L
#define ULONG_MAX  4294967295UL
#define LLONG_MIN  (-9223372036854775807LL - 1LL)
#define LLONG_MAX  9223372036854775807LL
#define ULLONG_MAX 18446744073709551615ULL
#define MB_LEN_MAX 1
#endif
