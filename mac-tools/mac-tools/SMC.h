// SMC.h — Apple System Management Controller 读取（仅风扇转速）。
// 移植自 MacMonitor（MIT），裁剪至只保留风扇读取所需接口。
// 通过 IOKit user-client 访问 AppleSMC，读取 F0Ac/F1Ac 等 flt 类型 SMC 键。
#ifndef SMC_H
#define SMC_H

#include <IOKit/IOKitLib.h>

#define KERNEL_INDEX_SMC 2

#define SMC_CMD_READ_BYTES 5
#define SMC_CMD_READ_KEYINFO 9

typedef struct {
  unsigned int dataSize;
  unsigned int dataType;
  char dataAttributes;
} SMCKeyData_keyInfo_t;

typedef char SMCBytes_t[32];

typedef struct {
  unsigned int key;
  SMCKeyData_keyInfo_t keyInfo;
  char result;
  char status;
  char data8;
  unsigned int data32;
  SMCBytes_t bytes;
} SMCKeyData_t;

// 打开 AppleSMC 连接。失败返回 0。连接长期复用，避免重复 IOServiceOpen。
io_connect_t SMCOpen(void);

// 关闭连接。
kern_return_t SMCClose(io_connect_t conn);

// 读取指定 4 字符 SMC 键的原始数据。
kern_return_t SMCReadKey(io_connect_t conn, const char *key, SMCKeyData_t *val);

// 读取 SMC 键并按 flt（IEEE-754 float）解析为 double。
// 风扇转速键（F0Ac/F1Ac）均为 flt 类型。失败或类型不符返回 0.0。
double SMCGetFloatValue(io_connect_t conn, const char *key);

#endif