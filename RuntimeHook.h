#pragma once
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#include <string.h>

static inline BOOL WCDMethodMatches(Method method, const char *result,
                                    unsigned count, const char *argument) {
    if (!method || method_getNumberOfArguments(method) != count) return NO;
    char type[128];
    method_getReturnType(method, type, sizeof(type));
    if (result && strcmp(type, result)) return NO;
    if (count == 3 && argument) {
        method_getArgumentType(method, 2, type, sizeof(type));
        if (strcmp(type, argument)) return NO;
    }
    return YES;
}

static inline BOOL WCDInstallMethod(Class cls, SEL selector, IMP replacement,
                                    IMP *original, const char *result,
                                    unsigned count, const char *argument) {
    if (!cls || *original) return NO;
    Method method = class_getInstanceMethod(cls, selector);
    if (!WCDMethodMatches(method, result, count, argument)) return NO;
    typedef void (*HookMessage)(Class, SEL, IMP, IMP *);
    HookMessage hook = (HookMessage)dlsym(RTLD_DEFAULT, "MSHookMessageEx");
    if (hook) {
        hook(cls, selector, replacement, original);
    } else {
        *original = method_getImplementation(method);
        if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
            *original = method_setImplementation(method, replacement);
        }
    }
    return *original != NULL;
}
