// SMC.h — Apple System Management Controller 读取（仅风扇转速）。
// 移植自 MacMonitor（MIT）。通过 IOKit user-client 访问 AppleSMC，
// 读取 F0Ac/F1Ac 等 flt 类型 SMC 键。
//
// 注意：SMCKeyData_t 的字段布局必须与 AppleSMC user-client 期望的二进制
// 协议完全一致（含 vers/pLimitData 等保留字段），不可裁剪，否则偏移错位导致读值为 0。
#ifndef SMC_H
#define SMC_H

#include <IOKit/IOKitLib.h>

#define KERNEL_INDEX_SMC 2

#define SMC_CMD_READ_BYTES 5
#define SMC_CMD_READ_INDEX 8
#define SMC_CMD_READ_KEYINFO 9

typedef struct {
  char major;
  char minor;
  char build;
  char reserved[1];
  unsigned short release;
} SMCKeyData_vers_t;

typedef struct {
  unsigned short version;
  unsigned short length;
  unsigned int cpuPLimit;
  unsigned int gpuPLimit;
  unsigned int memPLimit;
} SMCKeyData_pLimitData_t;

typedef struct {
  unsigned int dataSize;
  unsigned int dataType;
  char dataAttributes;
} SMCKeyData_keyInfo_t;

typedef char SMCBytes_t[32];

typedef struct {
  unsigned int key;
  SMCKeyData_vers_t vers;
  SMCKeyData_pLimitData_t pLimitData;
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
// 风扇转速键（F0Ac/F1Ac）在 Apple Silicon 上为 flt 类型。失败或类型不符返回 0.0。
double SMCGetFloatValue(io_connect_t conn, const char *key);

// 读取 SMC 键并按 fpe2（定点 15.2，2 字节）解析为 double。
// 风扇转速键在部分 Intel Mac 上为 fpe2 类型。失败或类型不符返回 0.0。
double SMCGetFPE2Value(io_connect_t conn, const char *key);

// 读取 SMC 键并按单字节无符号整数（ui8）解析。
// 风扇数量键 FNum 为此类型。失败返回 -1。
int SMCGetUInt8Value(io_connect_t conn, const char *key);

// 返回 SMC 键总数，便于枚举/诊断。
int SMCGetKeyCount(io_connect_t conn);

// 按索引枚举 SMC 键名（4 字符 + '\0'）。
kern_return_t SMCGetKeyFromIndex(io_connect_t conn, int index, char *outputKey);

#endif
