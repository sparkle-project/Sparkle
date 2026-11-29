//
//  main.m
//  InstallerLauncher
//
//  Created by Mayur Pawashe on 4/1/16.
//  Copyright © 2016 Sparkle Project. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "SUInstallerLauncher.h"
#import "SULog.h"
#import "SUCodeSigningVerifier.h"

@interface ServiceDelegate : NSObject <NSXPCListenerDelegate>
@end

@implementation ServiceDelegate

- (BOOL)listener:(NSXPCListener *)__unused listener shouldAcceptNewConnection:(NSXPCConnection *)newConnection {
    // This method is where the NSXPCListener configures, accepts, and resumes a new incoming NSXPCConnection.
    
    // Validate connection of clients to avoid any client from using the service.
    // This is a policy, not a security critical enforcement.
    {
        NSError *validationError = nil;
        SUValidateConnectionStatus validationStatus = [SUCodeSigningVerifier validateConnection:newConnection error:&validationError];
        switch (validationStatus) {
            case SUValidateConnectionStatusSetCodeSigningRequirementSuccess:
                break;
            case SUValidateConnectionStatusSetNoRequirementSuccess:
                break;
            case SUValidateConnectionStatusAPIFailure:
            case SUValidateConnectionStatusCodeSigningRequirementFailure:
            case SUValidateConectionNoSupportedValidationMethodFailure:
                SULog(SULogLevelError, @"Error: Installer XPC Service is rejecting new connection due to failing validation of XPC connection with status %lu and error: %@", validationStatus, validationError.localizedDescription);
                
                [newConnection invalidate];
                
                return NO;
        }
    }
    
    // Configure the connection.
    // First, set the interface that the exported object implements.
    newConnection.exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(SUInstallerLauncherProtocol)];
    
    // Next, set the object that the connection exports. All messages sent on the connection to this service will be sent to the exported object to handle. The connection retains the exported object.
    
    // Only apps that are sandboxed should be using the InstallerLauncher service.
    // For apps that use this service, we want to enforce that sandboxed apps can only update themselves and not update
    // arbitrary bundles. This will still allow sandboxed apps to contain helpers to update their bundle
    // as long as the helper is self contained.
    // An adhoc signed service may be used for development environments where the framework may be located beside the app.
    // We will carve out an exception for that case.
    BOOL isAdHocSigned = [SUCodeSigningVerifier mainExecutableIsAdHocSigned];
    SUInstallerLauncher *exportedObject = [[SUInstallerLauncher alloc] initWithRestrictingHostBundleToContainingBundle:!isAdHocSigned];
    newConnection.exportedObject = exportedObject;
    
    // Resuming the connection allows the system to deliver more incoming messages.
    [newConnection resume];
    
    // Returning YES from this method tells the system that you have accepted this connection. If you want to reject the connection for some reason, call -invalidate on the connection and return NO.
    return YES;
}

@end

int main(int __unused argc, const char * __unused argv[])
{
    // Create the delegate for the service.
    ServiceDelegate *delegate = [ServiceDelegate new];
    
    // Set up the one NSXPCListener for this service. It will handle all incoming connections.
    NSXPCListener *listener = [NSXPCListener serviceListener];
    listener.delegate = delegate;
    
    // Resuming the serviceListener starts this service. This method does not return.
    [listener resume];
    return 0;
}
