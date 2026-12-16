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

        // Give the portal user a real permission set so the checklist's
        // granted path is exercised through a Partner Community user session.
        List<PermissionSet> sigPermSets = [
            SELECT Id
            FROM PermissionSet
            WHERE Name = 'SIG_Portal_Signature_Pad'
            LIMIT 1
        ];
        if (!sigPermSets.isEmpty()) {
            insert new PermissionSetAssignment(
                AssigneeId = portalUser.Id,
                PermissionSetId = sigPermSets[0].Id
            );
        }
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

            // Roles
            System.assertEquals(1, res.roles.size());
            System.assertEquals('Dealer Principal', res.roles[0].value);
            System.assert(res.roles[0].meaning.contains('Whole dealership'),
                'Dealer Principal meaning must explain whole-dealership scope');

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

            // Checklist
            System.assertEquals(8, res.checks.size());
            System.assertEquals(true, findCheck(res.checks, 'can-pay').granted);
            System.assertEquals(true, findCheck(res.checks, 'can-invoice').granted);
            System.assertEquals('Granted', findCheck(res.checks, 'can-pay').statusLabel);
            Integer sigAssignments = [
                SELECT COUNT()
                FROM PermissionSetAssignment
                WHERE AssigneeId = :portalUser.Id
                  AND PermissionSet.Name = 'SIG_Portal_Signature_Pad'
            ];
            System.assertEquals(sigAssignments > 0,
                findCheck(res.checks, 'signature-pad').granted,
                'Permission-set check must reflect the running user\'s real assignment');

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
            System.assertEquals(0, res.roles.size());
            System.assertEquals(false, findCheck(res.checks, 'can-pay').granted,
                'No features means Can Pay is not granted');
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
            System.assertEquals(1, res.roles.size());
            System.assertEquals('Sales Rep', res.roles[0].value);
            System.assert(res.roles[0].meaning.contains('Own rep scope'));
            System.assertEquals(1, res.scope.visibleApplicationCount,
                'A Sales Rep sees only applications attributed to them');
            System.assertEquals(1, res.features.size());
            System.assertEquals('Can Pay', res.features[0].label);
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
        for (DealerPortalMyAccessController.PermissionCheck check : res.checks) {
            System.assertEquals(true, check.bypassed,
                'Internal user checks are marked bypassed, not falsely missing: ' + check.key);
            System.assertEquals(true, check.granted);
        }
    }

    // ------------------------------------------------------------- pure helpers

    @IsTest
    static void permissionCheckMatrix() {
        Set<String> assigned = new Set<String>{ 'SIG_Portal_Signature_Pad' };

        List<DealerPortalMyAccessController.PermissionCheck> checks =
            DealerPortalMyAccessController.buildChecks(true, true, false, assigned);

        System.assertEquals(8, checks.size());
        System.assertEquals(true, findCheck(checks, 'can-pay').granted);
        System.assertEquals(false, findCheck(checks, 'can-pay').bypassed);
        System.assertEquals(false, findCheck(checks, 'can-invoice').granted);
        System.assertEquals(true, findCheck(checks, 'signature-pad').granted);
        System.assertEquals('Granted', findCheck(checks, 'signature-pad').statusLabel);
        System.assertEquals(false, findCheck(checks, 'contract-pdf').granted);
        System.assertEquals('Not granted', findCheck(checks, 'contract-pdf').statusLabel);
        System.assertEquals(false, findCheck(checks, 'portal-schema-read').granted);

        // Internal users bypass every row.
        List<DealerPortalMyAccessController.PermissionCheck> internalChecks =
            DealerPortalMyAccessController.buildChecks(false, false, false, new Set<String>());
        for (DealerPortalMyAccessController.PermissionCheck check : internalChecks) {
            System.assertEquals(true, check.bypassed);
            System.assertEquals(true, check.granted);
        }
    }

    @IsTest
    static void roleMeaningsAndFeatureSplitting() {
        List<DealerPortalMyAccessController.RoleInfo> roles =
            DealerPortalMyAccessController.buildRoles('Dealer Principal; Sales Rep; Territory Manager; Custom Role');
        System.assertEquals(4, roles.size());
        System.assert(roles[0].meaning.contains('Whole dealership'));
        System.assert(roles[1].meaning.contains('Own rep scope'));
        System.assert(roles[2].meaning.contains('Own rep scope'));
        System.assert(roles[3].meaning.contains('Own rep scope'));

        List<DealerPortalMyAccessController.FeatureInfo> features =
            DealerPortalMyAccessController.buildFeatures('Can Pay; Can Invoice');
        System.assertEquals(2, features.size());
        System.assertEquals('Can Pay', features[0].label);
        System.assertEquals('Can Invoice', features[1].label);

        System.assertEquals(0, DealerPortalMyAccessController.buildRoles(null).size());
        System.assertEquals(0, DealerPortalMyAccessController.buildFeatures('  ').size());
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