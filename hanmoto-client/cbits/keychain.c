#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <stdlib.h>
#include <string.h>

/* Build the generic-password query. An explicit keychain keeps test and
 * separately managed credential stores out of the user's default keychain. */
static CFMutableDictionaryRef query_for(const char *account, const char *path, int adding) {
    CFStringRef name = CFStringCreateWithCString(NULL, account, kCFStringEncodingUTF8);
    if (!name) return NULL;
    CFMutableDictionaryRef query = CFDictionaryCreateMutable(NULL, 0,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (query) {
        CFDictionarySetValue(query, kSecClass, kSecClassGenericPassword);
        CFDictionarySetValue(query, kSecAttrService, CFSTR("org.hanmoto.cli"));
        CFDictionarySetValue(query, kSecAttrAccount, name);
    }
    CFRelease(name);
    if (!query || !path || !*path) return query;

    SecKeychainRef keychain = NULL;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    OSStatus status = SecKeychainOpen(path, &keychain);
#pragma clang diagnostic pop
    if (status != errSecSuccess) {
        CFRelease(query);
        return NULL;
    }
    if (adding) {
        CFDictionarySetValue(query, kSecUseKeychain, keychain);
    } else {
        const void *entry = keychain;
        CFArrayRef search = CFArrayCreate(NULL, &entry, 1, &kCFTypeArrayCallBacks);
        if (search) {
            CFDictionarySetValue(query, kSecMatchSearchList, search);
            CFRelease(search);
        } else {
            CFRelease(query);
            query = NULL;
        }
    }
    CFRelease(keychain);
    return query;
}

int hanmoto_keychain_read(const char *account, const char *path, char **output, size_t *length) {
    CFMutableDictionaryRef query = query_for(account, path, 0);
    if (!query) return 2;
    CFDictionarySetValue(query, kSecReturnData, kCFBooleanTrue);
    CFTypeRef value = NULL;
    OSStatus status = SecItemCopyMatching(query, &value);
    CFRelease(query);
    if (status != errSecSuccess) return status == errSecItemNotFound ? 1 : 2;

    if (!value) return 2;
    CFIndex size = CFGetTypeID(value) == CFDataGetTypeID() ? CFDataGetLength(value) : -1;
    char *buffer = size > 0 && size <= 65536 ? malloc((size_t)size) : NULL;
    if (buffer) memcpy(buffer, CFDataGetBytePtr(value), (size_t)size);
    CFRelease(value);
    if (!buffer) return 2;
    *output = buffer;
    *length = (size_t)size;
    return 0;
}

int hanmoto_keychain_write(const char *account, const char *path, const char *value, size_t length) {
    if (length == 0 || length > 65536) return 2;
    CFMutableDictionaryRef query = query_for(account, path, 0);
    if (!query) return 2;
    CFDataRef data = CFDataCreate(NULL, (const UInt8 *)value, (CFIndex)length);
    if (!data) { CFRelease(query); return 2; }
    const void *key = kSecValueData;
    const void *attribute = data;
    CFDictionaryRef values = CFDictionaryCreate(NULL, &key, &attribute, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    OSStatus status = values ? SecItemUpdate(query, values) : errSecAllocate;
    if (status == errSecItemNotFound) {
        CFMutableDictionaryRef addition = query_for(account, path, 1);
        if (addition) {
            CFDictionarySetValue(addition, kSecValueData, data);
            status = SecItemAdd(addition, NULL);
            CFRelease(addition);
        }
    }
    if (values) CFRelease(values);
    CFRelease(data);
    CFRelease(query);
    return status == errSecSuccess ? 0 : 2;
}

int hanmoto_keychain_delete(const char *account, const char *path) {
    CFMutableDictionaryRef query = query_for(account, path, 0);
    if (!query) return 2;
    OSStatus status = SecItemDelete(query);
    CFRelease(query);
    return status == errSecSuccess || status == errSecItemNotFound ? 0 : 2;
}
