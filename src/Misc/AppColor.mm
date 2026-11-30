//
//  AppUIColor.m
//  iOSAnixart
//
//  Created by Toilettrauma on 18.08.2024.
//

#import <Foundation/Foundation.h>
#import "AppColor.h"

// Anixart-style palette (sampled from the Android app)
static UIColor* AXHex(uint32_t rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1.0];
}
static const uint32_t kAnixartAccent = 0xF04E5C;

@implementation AppDefaultDarkTheme
-(UIColor*)backgroundColor {
    return AXHex(0x121212);
}
-(UIColor*)foregroundColor1 {
    return AXHex(0x1E1E1E);
}
-(UIColor*)foregroundColor2 {
    return AXHex(0x2A2A2A);
}
-(UIColor*)primaryColor {
    return AXHex(kAnixartAccent);
}
-(UIColor*)secondaryColor {
    return AXHex(0x64B5F6);
}
-(UIColor*)alertColor {
    return AXHex(0xEF5350);
}
-(UIColor*)successColor {
    return AXHex(0x66BB6A);
}
-(UIColor*)idleColor {
    return AXHex(0xFFD740);
}
-(UIColor*)textColor {
    return AXHex(0xFFFFFF);
}
-(UIColor*)textSecondaryColor {
    return AXHex(0xB3B3B3);
}
-(UIColor*)textShyColor {
    return AXHex(0x8A8A8A);
}
@end

@implementation AppDefaultLightTheme
-(UIColor*)backgroundColor {
    return AXHex(0xFFFFFF);
}
-(UIColor*)foregroundColor1 {
    return AXHex(0xF5F5F5);
}
-(UIColor*)foregroundColor2 {
    return AXHex(0xEFEFEF);
}
-(UIColor*)primaryColor {
    return AXHex(kAnixartAccent);
}
-(UIColor*)secondaryColor {
    return AXHex(0x1E88E5);
}
-(UIColor*)alertColor {
    return AXHex(0xF44336);
}
-(UIColor*)successColor {
    return AXHex(0x4CAF50);
}
-(UIColor*)idleColor {
    return AXHex(0xFFC400);
}
-(UIColor*)textColor {
    return AXHex(0x212121);
}
-(UIColor*)textSecondaryColor {
    return AXHex(0x757575);
}
-(UIColor*)textShyColor {
    return AXHex(0x9E9E9E);
}
@end

struct AppThemes {
    id<AppColorTheme> light;
    id<AppColorTheme> dark;
};
@implementation AppColorProvider
static UIUserInterfaceStyle default_style = UIUserInterfaceStyleDark;
static AppThemes app_themes = {
    .light = [AppDefaultLightTheme new],
    .dark = [AppDefaultDarkTheme new]
};

+(id<AppColorTheme>)getThemeForStyle:(UIUserInterfaceStyle)style {
    auto getTheme = [](const UIUserInterfaceStyle style) -> id<AppColorTheme> {
        switch (style) {
            case UIUserInterfaceStyleLight:
                return app_themes.light;
            case UIUserInterfaceStyleDark:
                return app_themes.dark;
            default:
                return nil;
        }
    };
    id<AppColorTheme> theme = getTheme(style);
    if (!theme) {
        // Unspecified
        theme = getTheme(default_style);
    }
    return theme;
}
+(void)setTheme:(id<AppColorTheme>)theme forStyle:(UIUserInterfaceStyle)style {
    switch (style) {
        case UIUserInterfaceStyleLight:
            app_themes.light = theme;
            return;
        case UIUserInterfaceStyleDark:
            app_themes.dark = theme;
            return;
        default:
            return;
    }
}
+(UIColor*)colorFromThemeDynamic:(app_theme_color_getter_t)getter {
    return [UIColor colorWithDynamicProvider:^UIColor*(UITraitCollection* trait_collection) {
        id<AppColorTheme> theme = [self getThemeForStyle:trait_collection.userInterfaceStyle];
        return getter(theme);
    }];
}

+(UIColor*)backgroundColor {
    return [AppColorProvider colorFromThemeDynamic:^UIColor*(id<AppColorTheme> theme){
        return [theme backgroundColor];
    }];
}
+(UIColor*)foregroundColor1 {
    return [AppColorProvider colorFromThemeDynamic:^UIColor*(id<AppColorTheme> theme){
        return [theme foregroundColor1];
    }];
}
+(UIColor*)foregroundColor2 {
    return [AppColorProvider colorFromThemeDynamic:^UIColor*(id<AppColorTheme> theme){
        return [theme foregroundColor2];
    }];
}
+(UIColor*)primaryColor {
    return [AppColorProvider colorFromThemeDynamic:^UIColor*(id<AppColorTheme> theme){
        return [theme primaryColor];
    }];
}
+(UIColor*)secondaryColor {
    return [AppColorProvider colorFromThemeDynamic:^UIColor*(id<AppColorTheme> theme){
        return [theme secondaryColor];
    }];
}
+(UIColor*)alertColor {
    return [AppColorProvider colorFromThemeDynamic:^UIColor*(id<AppColorTheme> theme){
        return [theme alertColor];
    }];
}
+(UIColor*)successColor {
    return [AppColorProvider colorFromThemeDynamic:^UIColor*(id<AppColorTheme> theme){
        return [theme successColor];
    }];
}
+(UIColor*)idleColor {
    return [AppColorProvider colorFromThemeDynamic:^UIColor*(id<AppColorTheme> theme){
        return [theme idleColor];
    }];
}
+(UIColor*)textColor {
    return [AppColorProvider colorFromThemeDynamic:^UIColor*(id<AppColorTheme> theme){
        return [theme textColor];
    }];
}
+(UIColor*)textSecondaryColor {
    return [AppColorProvider colorFromThemeDynamic:^UIColor*(id<AppColorTheme> theme){
        return [theme textSecondaryColor];
    }];
}
+(UIColor*)textShyColor {
    return [AppColorProvider colorFromThemeDynamic:^UIColor*(id<AppColorTheme> theme){
        return [theme textShyColor];
    }];
}
@end
