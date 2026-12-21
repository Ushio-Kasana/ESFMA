#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Language codes: "en", "zh-Hans", "ja", "ko", "hi", "de", "ru".
FOUNDATION_EXPORT NSString *ESFMACurrentLanguage(void);
FOUNDATION_EXPORT void ESFMASetCurrentLanguage(NSString *code);
// @[ @[code, native name], ... ] in menu order.
FOUNDATION_EXPORT NSArray<NSArray<NSString *> *> *ESFMASupportedLanguages(void);
// UI text for the current language. The English text is the key. Unknown text is returned as is.
FOUNDATION_EXPORT NSString *ESFMATr(NSString *key);

NS_ASSUME_NONNULL_END
