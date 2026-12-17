@IsTest
private class DealerPortalMyAccessControllerTest {

    @TestSetup
    static void setup() {
        Account dealer = TestDataFactory.createDealer(true);
        User portalUser = TestDataFactory.createPortalUser(dealer.Id, true);

        Contact c = [
            SELECT Id, AccountId
            FROM Contact
            WHERE Id = :portalUser.ContactId
            LIMIT 1
        ];
        c.Portal_Roles__c = 'Dealer Principal';
        c.Features__c = 'Can Pay;Can Invoice';
        update c;

        Dealer_Location__c loc = new Dealer_Location__c(
            Name = 'Toronto Primary',
            Site_Code__c = 'TOR1',
            City__c = 'Toronto',
            Province__c = 'ON',
            Street__c = '123 Main Street',
            Postal_Code__c = 'M5V 0A1',
            Location_Status__c = 'Active'
        );
        insert loc;

        insert new Contact_Location__c(
            Contact__c = c.Id,
            Location__c = loc.Id,
            Is_Primary__c = true,
            Active_From__c = Date.today()
        );

        insert new Dealer_Coverage__c(
            Dealer__c = dealer.Id,
            Location__c = loc.Id,
            Coverage_Type__c = 'Exclusive',
            Active_From__c = Date.today()
        );

        insert new Application__c(
            Dealer_Name__c = dealer.Id,
            Sales_Rep__c = c.Id
        );
        // Unattributed application at the same dealership, owned by the
        // internal test user (not the portal user).
        insert new Application__c(
            Dealer_Name__c = dealer.Id
        );
    }

    private static User primaryPortalUser() {
        return [
            SELECT Id, ContactId, Name, UserType, Profile.Name
            FROM User
            WHERE Alias = 'ptlu'
              AND ContactId != null
            LIMIT 1
        ];
    }

    private static Account primaryDealer() {
        return [
            SELECT Id, Name
            FROM Account
            WHERE Name LIKE 'Test Dealer%'
            ORDER BY CreatedDate ASC
            LIMIT 1
        ];
    }

    private static DealerPortalMyAccessController.PermissionCheck findCheck(
            List<DealerPortalMyAccessController.PermissionCheck> checks, String key) {
        for (DealerPortalMyAccessController.PermissionCheck check : checks) {
            if (check.key == key) {
                return check;
            }
        }
        return null;
    }

    // ------------------------------------------------------- portal user path

    @IsTest
    static void portalUserDealerPrincipalSeesOwnAccess() {
        User portalUser = primaryPortalUser();
        Account dealer = primaryDealer();
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            DealerPortalMyAccessController.MyAccessResult res =
                DealerPortalMyAccessController.getMyAccess();

            System.assertEquals(true, res.isPortalUser, 'Runs as a portal user');
            System.assertEquals(false, res.accessDenied, 'Dealer Principal is not denied');
            System.assertEquals('Dealer Principal — whole dealership access', res.accessHeadline);

            // Identity
            System.assertEquals(portalUser.Name, res.identity.name);
            System.assertNotEquals(null, portalUser.ContactId, 'Portal user must have a contact');
            System.assertEquals(true, res.identity.contactLinked);
            System.assertEquals(true, res.identity.dealershipLinked);
            System.assertEquals(dealer.Name, res.identity.dealerName);
            System.assertEquals('Partner Community Login User Custom', res.identity.profileName);

            // Feature chips
            System.assertEquals(2, res.features.size());

            // Location
            System.assertEquals(1, res.locations.size());
            System.assertEquals(true, res.locations[0].isPrimary);
            System.assertEquals('TOR1', res.locations[0].siteCode);
            System.assertEquals('Toronto', res.locations[0].city);
            System.assertEquals('ON', res.locations[0].province);

            // Coverage
            System.assertEquals(1, res.coverage.size());
            System.assertEquals('Exclusive', res.coverage[0].coverageType);
            System.assertEquals('TOR1', res.coverage[0].siteCode);

            // Access checklist — one row per Contact.Features__c value.
            System.assertEquals(5, res.checks.size(),
                'Checklist must contain exactly the five Contact feature values');
            System.assertEquals(true, findCheck(res.checks, 'can-pay').granted);
            System.assertEquals(true, findCheck(res.checks, 'can-invoice').granted);
            System.assertEquals(false, findCheck(res.checks, 'can-bulk-pay').granted);
            System.assertEquals(false, findCheck(res.checks, 'can-sign').granted);
            System.assertEquals(false, findCheck(res.checks, 'can-cancel-application').granted);
            System.assertEquals('Granted', findCheck(res.checks, 'can-pay').statusLabel);
            System.assertEquals('Not granted', findCheck(res.checks, 'can-sign').statusLabel);

            // Every row is sourced from the contact record, never a permission set.
            for (DealerPortalMyAccessController.PermissionCheck check : res.checks) {
                System.assert(check.source.startsWith('Contact.Features__c'),
                    'Check source must be the Contact feature: ' + check.key);
                System.assert(!check.source.toLowerCase().contains('permission set'),
                    'Check source must not reference a permission set: ' + check.key);
            }

            // Effective record scope
            System.assertEquals('Whole dealership', res.scope.label);
            System.assertEquals(2, res.scope.visibleApplicationCount,
                'Dealer Principal sees both applications at the dealership');
            System.assertEquals(true, res.scope.dealershipWide);
        }
        Test.stopTest();
    }

    @IsTest
    static void portalUserWithoutRoleIsDenied() {
        Account dealer = primaryDealer();
        User repUser = TestDataFactory.createPortalUser(dealer.Id, true);

        // Explicitly blank roles/features on the new portal contact.
        Contact c = [
            SELECT Id, Portal_Roles__c, Features__c
            FROM Contact
            WHERE Id = :repUser.ContactId
            LIMIT 1
        ];
        c.Portal_Roles__c = null;
        c.Features__c = null;
        update c;

        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(repUser) {
            DealerPortalMyAccessController.MyAccessResult res =
                DealerPortalMyAccessController.getMyAccess();

            System.assertEquals(true, res.isPortalUser);
            System.assertEquals(true, res.accessDenied, 'Blank roles must deny access');
            System.assertEquals('No role assigned — no access', res.accessHeadline);
            System.assertEquals('No access', res.scope.label);
            System.assertEquals(0, res.scope.visibleApplicationCount,
                'A portal user with no role sees no applications');
            System.assertEquals(5, res.checks.size());
            for (DealerPortalMyAccessController.PermissionCheck check : res.checks) {
                System.assertEquals(false, check.granted,
                    'Blank Features__c grants no feature check: ' + check.key);
            }
        }
        Test.stopTest();
    }

    @IsTest
    static void portalUserSalesRepSeesOnlyOwnScope() {
        Account dealer = primaryDealer();
        User repUser = TestDataFactory.createPortalUser(dealer.Id, true);

        Contact c = [
            SELECT Id
            FROM Contact
            WHERE Id = :repUser.ContactId
            LIMIT 1
        ];
        c.Portal_Roles__c = 'Sales Rep';
        c.Features__c = 'Can Pay';
        update c;

        // A third application attributed to this rep. The two @TestSetup
        // applications belong to the Dealer Principal contact / remain unowned.
        Application__c a3 = new Application__c(
            Dealer_Name__c = dealer.Id,
            Sales_Rep__c = c.Id
        );
        insert a3;
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(repUser) {
            DealerPortalMyAccessController.MyAccessResult res =
                DealerPortalMyAccessController.getMyAccess();
            System.assertEquals('Rep-scoped portal access', res.accessHeadline);
            System.assertEquals('Own rep scope', res.scope.label);
            System.assertEquals(1, res.scope.visibleApplicationCount,
                'A Sales Rep sees only applications attributed to them');
            System.assertEquals(1, res.features.size());
            System.assertEquals('Can Pay', res.features[0].label);
        }
        Test.stopTest();
    }

    @IsTest
    static void portalUserFeatureValuesDriveEveryCheck() {
        Account dealer = primaryDealer();
        User repUser = TestDataFactory.createPortalUser(dealer.Id, true);

        Contact c = [
            SELECT Id
            FROM Contact
            WHERE Id = :repUser.ContactId
            LIMIT 1
        ];
        c.Portal_Roles__c = 'Sales Rep';
        c.Features__c = 'Can Bulk Pay;Can Sign;Can Cancel Application';
        update c;

        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(repUser) {
            DealerPortalMyAccessController.MyAccessResult res =
                DealerPortalMyAccessController.getMyAccess();

            System.assertEquals(5, res.checks.size());
            System.assertEquals(false, findCheck(res.checks, 'can-pay').granted);
            System.assertEquals(false, findCheck(res.checks, 'can-invoice').granted);
            System.assertEquals(true, findCheck(res.checks, 'can-bulk-pay').granted);
            System.assertEquals(true, findCheck(res.checks, 'can-sign').granted);
            System.assertEquals(true, findCheck(res.checks, 'can-cancel-application').granted);
            System.assertEquals('Granted', findCheck(res.checks, 'can-sign').statusLabel);
            System.assertEquals('Not granted', findCheck(res.checks, 'can-pay').statusLabel);
        }
        Test.stopTest();
    }

    /**
     * Assigning the historical portal permission sets must not grant or change
     * any checklist row: access is read from Contact.Features__c only.
     */
    @IsTest
    static void permissionSetsDoNotAffectChecklist() {
        User portalUser = primaryPortalUser();
        PortalApplicationAccess.resetCache();

        List<PermissionSet> legacyPermSets = [
            SELECT Id
            FROM PermissionSet
            WHERE Name IN (
                'SIG_Portal_Signature_Pad',
                'Cancellation_Portal_User',
                'Cancellation_Portal_File_Access',
                'DealerPortal_Contract_PDF_Access',
                'Dealer_Portal_Schema_Read',
                'Dealer_Portal_Option_Read'
            )
        ];
        if (!legacyPermSets.isEmpty()) {
            List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>();
            for (PermissionSet ps : legacyPermSets) {
                assignments.add(new PermissionSetAssignment(
                    AssigneeId = portalUser.Id,
                    PermissionSetId = ps.Id
                ));
            }
            insert assignments;
        }

        Test.startTest();
        System.runAs(portalUser) {
            DealerPortalMyAccessController.MyAccessResult res =
                DealerPortalMyAccessController.getMyAccess();

            System.assertEquals(5, res.checks.size());
            // Contact has Can Pay;Can Invoice only.
            System.assertEquals(true, findCheck(res.checks, 'can-pay').granted);
            System.assertEquals(true, findCheck(res.checks, 'can-invoice').granted);
            System.assertEquals(false, findCheck(res.checks, 'can-sign').granted,
                'SIG_Portal_Signature_Pad assignment must not grant Can Sign');
            System.assertEquals(false, findCheck(res.checks, 'can-cancel-application').granted,
                'Cancellation permission sets must not grant Can Cancel Application');
        }
        Test.stopTest();
    }

    // ------------------------------------------------------- internal user path

    @IsTest
    static void internalUserChecksAreBypassed() {
        Test.startTest();
        DealerPortalMyAccessController.MyAccessResult res =
            DealerPortalMyAccessController.getMyAccess();
        Test.stopTest();

        System.assertEquals(false, res.isPortalUser);
        System.assertEquals(false, res.accessDenied);
        System.assert(res.accessHeadline.contains('Internal user'));
        System.assertEquals('Internal user', res.scope.label);
        System.assertNotEquals(null, res.scope.visibleApplicationCount);
        System.assertEquals(5, res.checks.size());
        for (DealerPortalMyAccessController.PermissionCheck check : res.checks) {
            System.assertEquals(true, check.bypassed,
                'Internal user checks are marked bypassed, not falsely missing: ' + check.key);
            System.assertEquals(true, check.granted);
            System.assert(check.source.startsWith('Contact.Features__c'));
        }
    }

    // ------------------------------------- Dealer Principal feature editing

    @IsTest
    static void dealerPrincipalCanToggleEachFeatureOnAndOff() {
        User portalUser = primaryPortalUser();
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            Map<String, String> keyToValue = new Map<String, String>{
                'can-pay' => 'Can Pay',
                'can-invoice' => 'Can Invoice',
                'can-bulk-pay' => 'Can Bulk Pay',
                'can-sign' => 'Can Sign',
                'can-cancel-application' => 'Can Cancel Application'
            };
            for (String key : keyToValue.keySet()) {
                String value = keyToValue.get(key);

                DealerPortalMyAccessController.MyAccessResult enabledResult =
                    DealerPortalMyAccessController.setFeatureAccess(key, true);
                System.assertEquals(true, findCheck(enabledResult.checks, key).granted,
                    'Feature should be granted after enabling: ' + key);
                Contact afterOn = [
                    SELECT Features__c
                    FROM Contact
                    WHERE Id = :portalUser.ContactId
                    LIMIT 1
                ];
                System.assert(String.valueOf(afterOn.Features__c).contains(value),
                    'Features__c must contain ' + value + ' after enabling ' + key);

                DealerPortalMyAccessController.MyAccessResult disabledResult =
                    DealerPortalMyAccessController.setFeatureAccess(key, false);
                System.assertEquals(false, findCheck(disabledResult.checks, key).granted,
                    'Feature should be not granted after disabling: ' + key);
                Contact afterOff = [
                    SELECT Features__c
                    FROM Contact
                    WHERE Id = :portalUser.ContactId
                    LIMIT 1
                ];
                String featuresAfterOff = afterOff.Features__c == null ? '' : afterOff.Features__c;
                System.assert(!featuresAfterOff.contains(value),
                    'Features__c must not contain ' + value + ' after disabling ' + key);
            }
        }
        Test.stopTest();
    }

    @IsTest
    static void nonDealerPrincipalIsRefusedAndContactUnchanged() {
        Account dealer = primaryDealer();
        User repUser = TestDataFactory.createPortalUser(dealer.Id, true);
        Contact c = [
            SELECT Id
            FROM Contact
            WHERE Id = :repUser.ContactId
            LIMIT 1
        ];
        c.Portal_Roles__c = 'Sales Rep';
        c.Features__c = 'Can Pay';
        update c;
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(repUser) {
            Boolean refused = false;
            try {
                DealerPortalMyAccessController.setFeatureAccess('can-sign', true);
            } catch (AuraHandledException e) {
                refused = true;
                System.assert(e.getMessage().contains('Dealer Principal'),
                    'Refusal should explain the role requirement: ' + e.getMessage());
            }
            System.assertEquals(true, refused,
                'A non-Dealer-Principal must not be able to change features');

            DealerPortalMyAccessController.MyAccessResult res =
                DealerPortalMyAccessController.getMyAccess();
            System.assertEquals(false, res.canEditFeatures,
                'canEditFeatures must be false for a Sales Rep');
        }
        Test.stopTest();

        Contact after = [
            SELECT Features__c
            FROM Contact
            WHERE Id = :c.Id
            LIMIT 1
        ];
        System.assertEquals('Can Pay', after.Features__c,
            'Contact Features__c must be unchanged after a refused edit');
    }

    @IsTest
    static void togglingOneFeaturePreservesTheOthers() {
        User portalUser = primaryPortalUser();
        Contact c = [
            SELECT Id
            FROM Contact
            WHERE Id = :portalUser.ContactId
            LIMIT 1
        ];
        c.Features__c = 'Can Pay;Can Invoice;Can Sign';
        update c;
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            DealerPortalMyAccessController.setFeatureAccess('can-invoice', false);
            Contact afterRemove = [
                SELECT Features__c
                FROM Contact
                WHERE Id = :c.Id
                LIMIT 1
            ];
            System.assertEquals('Can Pay;Can Sign', afterRemove.Features__c,
                'Removing one feature must preserve the other values');

            DealerPortalMyAccessController.setFeatureAccess('can-bulk-pay', true);
            Contact afterAdd = [
                SELECT Features__c
                FROM Contact
                WHERE Id = :c.Id
                LIMIT 1
            ];
            System.assertEquals('Can Pay;Can Bulk Pay;Can Sign', afterAdd.Features__c,
                'Adding one feature must preserve the other values');
        }
        Test.stopTest();
    }

    @IsTest
    static void unknownFeatureKeyIsRejected() {
        User portalUser = primaryPortalUser();
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            Boolean refused = false;
            try {
                DealerPortalMyAccessController.setFeatureAccess('can-delete-everything', true);
            } catch (AuraHandledException e) {
                refused = true;
                System.assert(e.getMessage().contains('Unknown access check'),
                    'Unknown keys should report a clear error: ' + e.getMessage());
            }
            System.assertEquals(true, refused, 'Unknown feature keys must be rejected');
        }
        Test.stopTest();

        Contact after = [
            SELECT Features__c
            FROM Contact
            WHERE Id = :portalUser.ContactId
            LIMIT 1
        ];
        System.assertEquals('Can Pay;Can Invoice', after.Features__c,
            'Contact must be unchanged after an unknown key is rejected');
    }

    @IsTest
    static void readOnlyPathIsUnaffectedByDealerPrincipalRole() {
        User portalUser = primaryPortalUser();
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            DealerPortalMyAccessController.MyAccessResult res =
                DealerPortalMyAccessController.getMyAccess();
            System.assertEquals(true, res.canEditFeatures,
                'Dealer Principal may edit access checks');
            System.assertEquals(5, res.checks.size());
            System.assertEquals(true, findCheck(res.checks, 'can-pay').granted);
            System.assertEquals(false, findCheck(res.checks, 'can-sign').granted);
            System.assertEquals('Granted', findCheck(res.checks, 'can-pay').statusLabel);
            System.assertEquals('Not granted', findCheck(res.checks, 'can-sign').statusLabel);
        }
        Test.stopTest();
    }

    @IsTest
    static void featureValueToggleHelpers() {
        System.assertEquals('Can Pay;Can Invoice;Can Sign',
            DealerPortalMyAccessController.applyFeatureValue(
                'Can Pay;Can Invoice', 'Can Sign', true));
        System.assertEquals('Can Pay;Can Sign',
            DealerPortalMyAccessController.applyFeatureValue(
                'Can Pay;Can Invoice;Can Sign', 'Can Invoice', false));
        System.assertEquals('can pay',
            DealerPortalMyAccessController.applyFeatureValue(
                'can pay', 'Can Pay', true),
            'Enabling a value already present (any casing) must not duplicate it');
        System.assertEquals('',
            DealerPortalMyAccessController.applyFeatureValue('Can Pay', 'Can Pay', false));
        System.assertEquals(true,
            DealerPortalMyAccessController.hasPortalRole('Sales Rep;Dealer Principal', 'Dealer Principal'));
        System.assertEquals(false,
            DealerPortalMyAccessController.hasPortalRole('Sales Rep;Territory Manager', 'Dealer Principal'));
    }

    // ------------------------------------------------------------- pure helpers

    @IsTest
    static void permissionCheckMatrix() {
        Set<String> features = new Set<String>{
            'can pay', 'can sign', 'can cancel application'
        };

        List<DealerPortalMyAccessController.PermissionCheck> checks =
            DealerPortalMyAccessController.buildChecks(true, features);

        System.assertEquals(5, checks.size());
        System.assertEquals(true, findCheck(checks, 'can-pay').granted);
        System.assertEquals(false, findCheck(checks, 'can-pay').bypassed);
        System.assertEquals(false, findCheck(checks, 'can-invoice').granted);
        System.assertEquals(false, findCheck(checks, 'can-bulk-pay').granted);
        System.assertEquals(true, findCheck(checks, 'can-sign').granted);
        System.assertEquals('Granted', findCheck(checks, 'can-sign').statusLabel);
        System.assertEquals(true, findCheck(checks, 'can-cancel-application').granted);
        System.assertEquals('Not granted', findCheck(checks, 'can-invoice').statusLabel);
        for (DealerPortalMyAccessController.PermissionCheck check : checks) {
            System.assert(check.source.startsWith('Contact.Features__c — '),
                'Source must be the contact feature: ' + check.key);
        }

        // Null / empty feature set grants nothing for a portal user.
        List<DealerPortalMyAccessController.PermissionCheck> none =
            DealerPortalMyAccessController.buildChecks(true, null);
        System.assertEquals(5, none.size());
        for (DealerPortalMyAccessController.PermissionCheck check : none) {
            System.assertEquals(false, check.granted);
            System.assertEquals(false, check.bypassed);
        }

        // Internal users bypass every row.
        List<DealerPortalMyAccessController.PermissionCheck> internalChecks =
            DealerPortalMyAccessController.buildChecks(false, new Set<String>());
        for (DealerPortalMyAccessController.PermissionCheck check : internalChecks) {
            System.assertEquals(true, check.bypassed);
            System.assertEquals(true, check.granted);
        }
    }

    @IsTest
    static void featureSplitting() {
        List<DealerPortalMyAccessController.FeatureInfo> features =
            DealerPortalMyAccessController.buildFeatures('Can Pay; Can Invoice');
        System.assertEquals(2, features.size());
        System.assertEquals('Can Pay', features[0].label);
        System.assertEquals('Can Invoice', features[1].label);

        System.assertEquals(0, DealerPortalMyAccessController.buildFeatures('  ').size());
        System.assertEquals(0, DealerPortalMyAccessController.buildFeatures(null).size());
    }

    @IsTest
    static void scopeHelpersAndContextCounts() {
        User portalUser = primaryPortalUser();
        Account dealer = primaryDealer();
        Id contactId = portalUser.ContactId;

        PortalApplicationAccess.PortalContext principal = new PortalApplicationAccess.PortalContext();
        principal.isPortalUser = true;
        principal.userId = portalUser.Id;
        principal.contactId = contactId;
        principal.accountId = dealer.Id;
        principal.roles = new Set<String>{ 'dealer principal' };

        System.assertEquals('Whole dealership', DealerPortalMyAccessController.scopeLabel(principal));
        System.assert(DealerPortalMyAccessController.accessHeadline(principal)
            .contains('Dealer Principal'));
        System.assertEquals(2, DealerPortalMyAccessController.countVisibleApplications(principal),
            'Dealer Principal counts every application at the dealership');

        PortalApplicationAccess.PortalContext rep = new PortalApplicationAccess.PortalContext();
        rep.isPortalUser = true;
        rep.userId = portalUser.Id;
        rep.contactId = contactId;
        rep.accountId = dealer.Id;
        rep.roles = new Set<String>{ 'sales rep' };
        System.assertEquals('Own rep scope', DealerPortalMyAccessController.scopeLabel(rep));
        System.assertEquals(1, DealerPortalMyAccessController.countVisibleApplications(rep),
            'A rep counts only the application attributed to that contact');

        PortalApplicationAccess.PortalContext noRole = new PortalApplicationAccess.PortalContext();
        noRole.isPortalUser = true;
        noRole.userId = portalUser.Id;
        noRole.contactId = contactId;
        noRole.accountId = dealer.Id;
        noRole.roles = new Set<String>();
        System.assertEquals('No access', DealerPortalMyAccessController.scopeLabel(noRole));
        System.assertEquals('No role assigned — no access',
            DealerPortalMyAccessController.accessHeadline(noRole));
        System.assertEquals(0, DealerPortalMyAccessController.countVisibleApplications(noRole),
            'No role means zero visible applications');

        PortalApplicationAccess.PortalContext noDealer = new PortalApplicationAccess.PortalContext();
        noDealer.isPortalUser = true;
        noDealer.userId = portalUser.Id;
        noDealer.roles = new Set<String>{ 'dealer principal' };
        System.assertEquals('No dealership contact linked — no access',
            DealerPortalMyAccessController.accessHeadline(noDealer));
        System.assertEquals(0, DealerPortalMyAccessController.countVisibleApplications(noDealer));

        PortalApplicationAccess.PortalContext internal = new PortalApplicationAccess.PortalContext();
        internal.isPortalUser = false;
        internal.userId = portalUser.Id;
        System.assertEquals('Internal user', DealerPortalMyAccessController.scopeLabel(internal));
        System.assertEquals(true, DealerPortalMyAccessController.isAccessDenied(internal) == false);
    }
}