#import "PythonBridge.h"
#include <Python/Python.h>

static BOOL gStarted = NO;

@implementation PythonBridge

+ (nullable NSString *)startWithExtraPath:(nullable NSString *)extraPath {
    if (gStarted) { return nil; }

    NSString *resourcePath = [[NSBundle mainBundle] resourcePath];
    // macOS: the standard library lives inside the embedded Python.framework (Contents/Frameworks).
    NSString *home = [[[NSBundle mainBundle] privateFrameworksPath]
                      stringByAppendingPathComponent:@"Python.framework/Versions/Current"];
    NSString *app = [resourcePath stringByAppendingPathComponent:@"app"];
    NSString *packages = [resourcePath stringByAppendingPathComponent:@"app_packages"];

    setenv("TTP_APP", app.UTF8String, 1);
    setenv("TTP_PACKAGES", packages.UTF8String, 1);
    if (extraPath) { setenv("TTP_EXTRA", extraPath.UTF8String, 1); } else { unsetenv("TTP_EXTRA"); }
    setenv("NO_COLOR", "1", 1);

    PyPreConfig preconfig;
    PyConfig config;
    PyStatus status;

    PyPreConfig_InitIsolatedConfig(&preconfig);
    preconfig.utf8_mode = 1;
    status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) {
        return [NSString stringWithFormat:@"Py_PreInitialize: %s", status.err_msg];
    }

    PyConfig_InitIsolatedConfig(&config);
    config.use_system_logger = 1;
    config.buffered_stdio = 0;
    // The app bundle is signed (read-only) and yt-dlp ships as .py sources: without a bytecode cache, every
    // launch recompiles yt-dlp on its first import. Keep the compiled .pyc in Library/Caches instead.
    config.write_bytecode = 1;
    config.install_signal_handlers = 0;
    config.use_environment = 1;

    wchar_t *whome = Py_DecodeLocale(home.UTF8String, NULL);
    status = PyConfig_SetString(&config, &config.home, whome);
    PyMem_RawFree(whome);
    if (PyStatus_Exception(status)) {
        PyConfig_Clear(&config);
        return [NSString stringWithFormat:@"PYTHONHOME: %s", status.err_msg];
    }

    NSString *caches = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
                        stringByAppendingPathComponent:@"pycache"];
    if (caches) {
        [[NSFileManager defaultManager] createDirectoryAtPath:caches withIntermediateDirectories:YES attributes:nil error:nil];
        wchar_t *wcache = Py_DecodeLocale(caches.UTF8String, NULL);
        status = PyConfig_SetString(&config, &config.pycache_prefix, wcache);
        PyMem_RawFree(wcache);
        if (PyStatus_Exception(status)) {
            PyConfig_Clear(&config);
            return [NSString stringWithFormat:@"pycache_prefix: %s", status.err_msg];
        }
    }

    status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) {
        return [NSString stringWithFormat:@"Py_Initialize: %s", status.err_msg];
    }

    const char *boot =
        "import os, sys, site\n"
        "site.addsitedir(os.environ['TTP_PACKAGES'])\n"
        "sys.path.insert(0, os.environ['TTP_APP'])\n"
        "_x = os.environ.get('TTP_EXTRA')\n"
        "if _x and os.path.exists(_x):\n"
        "    sys.path.insert(0, _x)\n"
        "import bridge\n";
    int rc = PyRun_SimpleString(boot);

    gStarted = YES;
    // Release the GIL so other threads can take it with PyGILState_Ensure.
    PyEval_SaveThread();

    if (rc != 0) { return @"Impossible de charger le module bridge (voir logs)"; }
    return nil;
}

+ (NSString *)call:(NSString *)function json:(NSString *)json {
    if (!gStarted) { return @"{\"ok\": false, \"error\": \"Python non démarré\"}"; }

    NSString *out = nil;
    PyGILState_STATE gil = PyGILState_Ensure();

    PyObject *module = PyImport_ImportModule("bridge");
    PyObject *fn = module ? PyObject_GetAttrString(module, function.UTF8String) : NULL;
    PyObject *result = fn ? PyObject_CallFunction(fn, "s", json.UTF8String) : NULL;

    if (result && PyUnicode_Check(result)) {
        const char *s = PyUnicode_AsUTF8(result);
        if (s) { out = [NSString stringWithUTF8String:s]; }
    }
    if (!out) {
        PyErr_Print();
        out = [NSString stringWithFormat:@"{\"ok\": false, \"error\": \"Appel Python %@ échoué\"}", function];
    }

    Py_XDECREF(result);
    Py_XDECREF(fn);
    Py_XDECREF(module);
    PyGILState_Release(gil);
    return out;
}

@end
