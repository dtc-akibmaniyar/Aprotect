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
        c.FirstName = 'Primary';
        c.LastName = 'DealerPrincipal';
        c.Portal_Roles__c = 'Dealer Principal';
        c.Features__c = 'Can Pay;Can Invoice';
        update c;

        // ---- Dealer team fixtures (same dealer account)

        // Other contact with an ACTIVE portal user -> must be listed.
        User activeMate = TestDataFactory.createPortalUser(dealer.Id, true);
        Contact activeContact = [
            SELECT Id
            FROM Contact
            WHERE Id = :activeMate.ContactId
            LIMIT 1
        ];
        activeContact.FirstName = 'Alex';
        activeContact.LastName = 'TeamActive';
        activeContact.Portal_Roles__c = 'Sales Rep';
        activeContact.Features__c = 'Can Pay;Can Sign';
        update activeContact;

        // Contact with NO portal user -> must never be listed.
        insert new Contact(
            FirstName = 'No',
            LastName = 'NoPortal',
            Email = 'noportal@example.invalid',
            AccountId = dealer.Id,
            Portal_Roles__c = 'Sales Rep'
        );

        // Contact whose portal user is INACTIVE -> must never be listed.
        User inactiveMate = TestDataFactory.createPortalUser(dealer.Id, true);
        Contact inactiveContact = [
            SELECT Id
            FROM Contact
            WHERE Id = :inactiveMate.ContactId
            LIMIT 1
        ];
        inactiveContact.FirstName = 'Ina';
        inactiveContact.LastName = 'InactivePortal';
        inactiveContact.Portal_Roles__c = 'Sales Rep';
        inactiveContact.Features__c = 'Can Pay';
        update inactiveContact;
        inactiveMate.IsActive = false;
        update inactiveMate;

        // Contact with an active portal user under a DIFFERENT dealer account.
        Account otherDealer = new Account(
            Name = 'Other Dealer Team Test ' + DateTime.now().getTime(),
            RecordTypeId = TestDataFactory.getRecordTypeId('Account', 'Dealer_Account'),
            Phone = '416-555-0199'
        );
        insert otherDealer;
        User otherMate = TestDataFactory.createPortalUser(otherDealer.Id, true);
        Contact otherContact = [
            SELECT Id
            FROM Contact
            WHERE Id = :otherMate.ContactId
            LIMIT 1
        ];
        otherContact.FirstName = 'Other';
        otherContact.LastName = 'OtherDealerPortal';
        otherContact.Portal_Roles__c = 'Sales Rep';
        otherContact.Features__c = 'Can Pay';
        update otherContact;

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
            WHERE Contact.LastName = 'DealerPrincipal'
              AND ContactId != null
            LIMIT 1
        ];
    }

    private static Contact contactByLastName(String lastName) {
        return [
            SELECT Id, Name, Email, AccountId, Portal_Roles__c, Features__c
            FROM Contact
            WHERE LastName = :lastName
            LIMIT 1
        ];
    }

    private static User userForContact(Id contactId) {
        return [
            SELECT Id, ContactId, Name, UserType, IsActive
            FROM User
            WHERE ContactId = :contactId
            LIMIT 1
        ];
    }

    private static DealerPortalMyAccessController.TeamMemberInfo findMember(
            List<DealerPortalMyAccessController.TeamMemberInfo> members, Id contactId) {
        for (DealerPortalMyAccessController.TeamMemberInfo m : members) {
            if (m.contactId == contactId) {
                return m;
            }
        }
        return null;
    }

    private static Boolean listContains(List<String> values, String target) {
        if (values == null) {
            return false;
        }
        for (String v : values) {
            if (v != null && v.trim().toLowerCase() == target.trim().toLowerCase()) {
                return true;
            }
        }
        return false;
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

    // ------------------------------------------------- dealer team management

    @IsTest
    static void dealerPrincipalSeesOnlyActivePortalTeamMembers() {
        User portalUser = primaryPortalUser();
        Contact activeContact = contactByLastName('TeamActive');
        Contact noPortalContact = contactByLastName('NoPortal');
        Contact inactiveContact = contactByLastName('InactivePortal');
        Contact otherDealerContact = contactByLastName('OtherDealerPortal');

        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            DealerPortalMyAccessController.MyAccessResult res =
                DealerPortalMyAccessController.getMyAccess();
            System.assertEquals(true, res.canManageTeam,
                'Dealer Principal may manage the dealer portal team');

            DealerPortalMyAccessController.TeamDirectory dir =
                DealerPortalMyAccessController.getDealerTeam();

            System.assertEquals(1, dir.members.size(),
                'Only same-account contacts with an active portal user are listed');
            DealerPortalMyAccessController.TeamMemberInfo member = dir.members[0];
            System.assertEquals(activeContact.Id, member.contactId);
            System.assertEquals('Alex TeamActive', member.name);
            System.assertEquals('Sales Rep', member.roles[0]);
            System.assertEquals(true, listContains(member.featureKeys, 'can-pay'));
            System.assertEquals(true, listContains(member.featureKeys, 'can-sign'));
            System.assertEquals(false, listContains(member.featureKeys, 'can-invoice'));

            // Own contact, no-portal contact, inactive user and cross-account
            // contacts must all be absent.
            System.assertEquals(null, findMember(dir.members, portalUser.ContactId),
                'The running user must not appear in their own team list');
            System.assertEquals(null, findMember(dir.members, noPortalContact.Id),
                'A contact with no portal user must not be listed');
            System.assertEquals(null, findMember(dir.members, inactiveContact.Id),
                'A contact with an inactive portal user must not be listed');
            System.assertEquals(null, findMember(dir.members, otherDealerContact.Id),
                'A contact on another dealer account must not be listed');

            System.assertEquals(4, dir.roleOptions.size(),
                'Portal role options must expose the exact allowed values');
            System.assertEquals(5, dir.featureOptions.size(),
                'Feature options must expose the five feature checks');
        }
        Test.stopTest();
    }

    @IsTest
    static void nonDealerPrincipalRefusedOnTeamReadAndWrite() {
        Contact activeContact = contactByLastName('TeamActive');
        User repUser = userForContact(activeContact.Id);
        Contact inactiveContact = contactByLastName('InactivePortal');

        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(repUser) {
            DealerPortalMyAccessController.MyAccessResult res =
                DealerPortalMyAccessController.getMyAccess();
            System.assertEquals(false, res.canManageTeam,
                'A Sales Rep must not see team management');

            Boolean readRefused = false;
            try {
                DealerPortalMyAccessController.getDealerTeam();
            } catch (AuraHandledException e) {
                readRefused = true;
                System.assert(e.getMessage().contains('Dealer Principal'),
                    'Read refusal should name the role: ' + e.getMessage());
            }
            System.assertEquals(true, readRefused,
                'A non-Dealer-Principal must not read the dealer team');

            Boolean roleRefused = false;
            try {
                DealerPortalMyAccessController.setTeamMemberRole(
                    inactiveContact.Id, 'Territory Manager', true);
            } catch (AuraHandledException e) {
                roleRefused = true;
                System.assert(e.getMessage().contains('Dealer Principal'),
                    'Role write refusal should name the role: ' + e.getMessage());
            }
            System.assertEquals(true, roleRefused,
                'A non-Dealer-Principal must not assign roles');

            Boolean featureRefused = false;
            try {
                DealerPortalMyAccessController.setTeamMemberFeature(
                    inactiveContact.Id, 'can-sign', true);
            } catch (AuraHandledException e) {
                featureRefused = true;
                System.assert(e.getMessage().contains('Dealer Principal'),
                    'Feature write refusal should name the role: ' + e.getMessage());
            }
            System.assertEquals(true, featureRefused,
                'A non-Dealer-Principal must not assign permissions');
        }
        Test.stopTest();

        Contact after = contactByLastName('InactivePortal');
        System.assertEquals('Sales Rep', after.Portal_Roles__c,
            'Roles must be unchanged after a refused write');
        System.assertEquals('Can Pay', after.Features__c,
            'Features must be unchanged after a refused write');
    }

    @IsTest
    static void dealerPrincipalAssignsRolesAndPermissionsPreservingExistingValues() {
        User portalUser = primaryPortalUser();
        Contact activeContact = contactByLastName('TeamActive');
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            DealerPortalMyAccessController.TeamDirectory dir =
                DealerPortalMyAccessController.setTeamMemberRole(
                    activeContact.Id, 'Territory Manager', true);

            Contact afterRoleAdd = [
                SELECT Portal_Roles__c, Features__c
                FROM Contact
                WHERE Id = :activeContact.Id
                LIMIT 1
            ];
            System.assert(afterRoleAdd.Portal_Roles__c.contains('Sales Rep'),
                'Adding a role must preserve the existing role: ' + afterRoleAdd.Portal_Roles__c);
            System.assert(afterRoleAdd.Portal_Roles__c.contains('Territory Manager'),
                'Adding a role must add the new role: ' + afterRoleAdd.Portal_Roles__c);
            System.assertEquals(true,
                listContains(findMember(dir.members, activeContact.Id).roles, 'Territory Manager'));

            DealerPortalMyAccessController.setTeamMemberFeature(
                activeContact.Id, 'can-sign', false);
            Contact afterFeatureRemove = [
                SELECT Portal_Roles__c, Features__c
                FROM Contact
                WHERE Id = :activeContact.Id
                LIMIT 1
            ];
            System.assertEquals('Can Pay', afterFeatureRemove.Features__c,
                'Removing one permission must preserve the other permissions');

            DealerPortalMyAccessController.setTeamMemberFeature(
                activeContact.Id, 'can-bulk-pay', true);
            Contact afterFeatureAdd = [
                SELECT Portal_Roles__c, Features__c
                FROM Contact
                WHERE Id = :activeContact.Id
                LIMIT 1
            ];
            System.assertEquals('Can Pay;Can Bulk Pay', afterFeatureAdd.Features__c,
                'Adding a permission must preserve existing permissions');

            DealerPortalMyAccessController.setTeamMemberRole(
                activeContact.Id, 'Sales Rep', false);
            Contact afterRoleRemove = [
                SELECT Portal_Roles__c, Features__c
                FROM Contact
                WHERE Id = :activeContact.Id
                LIMIT 1
            ];
            System.assertEquals('Territory Manager', afterRoleRemove.Portal_Roles__c,
                'Removing one role must preserve the other roles');
        }
        Test.stopTest();
    }

    @IsTest
    static void crossAccountTargetIsRejected() {
        User portalUser = primaryPortalUser();
        Contact otherDealerContact = contactByLastName('OtherDealerPortal');
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            Boolean roleRefused = false;
            try {
                DealerPortalMyAccessController.setTeamMemberRole(
                    otherDealerContact.Id, 'Territory Manager', true);
            } catch (AuraHandledException e) {
                roleRefused = true;
                System.assert(e.getMessage().contains('not under your dealer account'),
                    'Cross-account refusal should explain the account boundary: ' + e.getMessage());
            }
            System.assertEquals(true, roleRefused,
                'A contact on another dealer account must be rejected');

            Boolean featureRefused = false;
            try {
                DealerPortalMyAccessController.setTeamMemberFeature(
                    otherDealerContact.Id, 'can-pay', false);
            } catch (AuraHandledException e) {
                featureRefused = true;
                System.assert(e.getMessage().contains('not under your dealer account'),
                    'Cross-account refusal should explain the account boundary: ' + e.getMessage());
            }
            System.assertEquals(true, featureRefused,
                'Permissions on another dealer account must be rejected');
        }
        Test.stopTest();

        Contact after = [
            SELECT Portal_Roles__c, Features__c
            FROM Contact
            WHERE Id = :otherDealerContact.Id
            LIMIT 1
        ];
        System.assertEquals('Sales Rep', after.Portal_Roles__c);
        System.assertEquals('Can Pay', after.Features__c,
            'Cross-account contact must remain unchanged');
    }

    @IsTest
    static void invalidRoleAndFeatureValuesAreRejected() {
        User portalUser = primaryPortalUser();
        Contact activeContact = contactByLastName('TeamActive');
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            Boolean roleRefused = false;
            try {
                DealerPortalMyAccessController.setTeamMemberRole(
                    activeContact.Id, 'Super Admin', true);
            } catch (AuraHandledException e) {
                roleRefused = true;
                System.assert(e.getMessage().contains('Unknown portal role'),
                    'Unknown roles should report a clear error: ' + e.getMessage());
            }
            System.assertEquals(true, roleRefused, 'Unknown roles must be rejected');

            Boolean featureRefused = false;
            try {
                DealerPortalMyAccessController.setTeamMemberFeature(
                    activeContact.Id, 'can-delete-everything', true);
            } catch (AuraHandledException e) {
                featureRefused = true;
                System.assert(e.getMessage().contains('Unknown access check'),
                    'Unknown feature keys should report a clear error: ' + e.getMessage());
            }
            System.assertEquals(true, featureRefused,
                'Unknown feature keys must be rejected');
        }
        Test.stopTest();

        Contact after = [
            SELECT Portal_Roles__c, Features__c
            FROM Contact
            WHERE Id = :activeContact.Id
            LIMIT 1
        ];
        System.assertEquals('Sales Rep', after.Portal_Roles__c);
        System.assertEquals('Can Pay;Can Sign', after.Features__c,
            'Contact must be unchanged after invalid values are rejected');
    }

    @IsTest
    static void contactsWithoutActivePortalUsersAreExcludedAndRejected() {
        User portalUser = primaryPortalUser();
        Contact inactiveContact = contactByLastName('InactivePortal');
        Contact noPortalContact = contactByLastName('NoPortal');
        Contact ownContact = contactByLastName('DealerPrincipal');
        User inactiveUser = userForContact(inactiveContact.Id);

        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            Boolean inactiveRefused = false;
            try {
                DealerPortalMyAccessController.setTeamMemberFeature(
                    inactiveContact.Id, 'can-pay', false);
            } catch (AuraHandledException e) {
                inactiveRefused = true;
                System.assert(e.getMessage().contains('active portal user'),
                    'Inactive portal user should be rejected: ' + e.getMessage());
            }
            System.assertEquals(true, inactiveRefused,
                'A contact whose portal user is inactive cannot be targeted');

            Boolean noPortalRefused = false;
            try {
                DealerPortalMyAccessController.setTeamMemberRole(
                    noPortalContact.Id, 'Territory Manager', true);
            } catch (AuraHandledException e) {
                noPortalRefused = true;
                System.assert(e.getMessage().contains('active portal user'),
                    'Contact without a portal user should be rejected: ' + e.getMessage());
            }
            System.assertEquals(true, noPortalRefused,
                'A contact without a portal user cannot be targeted');

            Boolean ownRefused = false;
            try {
                DealerPortalMyAccessController.setTeamMemberFeature(
                    ownContact.Id, 'can-pay', false);
            } catch (AuraHandledException e) {
                ownRefused = true;
                System.assert(e.getMessage().contains('your own portal access'),
                    'Own contact should be rejected: ' + e.getMessage());
            }
            System.assertEquals(true, ownRefused,
                'A Dealer Principal cannot target their own contact here');
        }
        Test.stopTest();

        System.assertEquals(false, inactiveUser.IsActive,
            'Inactive portal user must still be inactive');
        Contact inactiveAfter = [
            SELECT Features__c
            FROM Contact
            WHERE Id = :inactiveContact.Id
            LIMIT 1
        ];
        System.assertEquals('Can Pay', inactiveAfter.Features__c,
            'Deactivated portal user contact must remain unchanged');
        Contact ownAfter = [
            SELECT Features__c
            FROM Contact
            WHERE Id = :ownContact.Id
            LIMIT 1
        ];
        System.assertEquals('Can Pay;Can Invoice', ownAfter.Features__c,
            'Own contact must remain unchanged');
    }

    @IsTest
    static void multiSelectValueHelper() {
        System.assertEquals('Territory Manager;Sales Rep',
            DealerPortalMyAccessController.applyMultiSelectValue(
                'Territory Manager', 'Sales Rep', true));
        System.assertEquals('Territory Manager',
            DealerPortalMyAccessController.applyMultiSelectValue(
                'Territory Manager;Sales Rep', 'Sales Rep', false));
        System.assertEquals('sales rep',
            DealerPortalMyAccessController.applyMultiSelectValue(
                'sales rep', 'Sales Rep', true),
            'Enabling an existing value in any casing must not duplicate it');
    }

    // ------------------------------------------- dealer locations & mapping

    private static DealerPortalMyAccessController.LocationOptionInfo findLocation(
            List<DealerPortalMyAccessController.LocationOptionInfo> locations, String siteCode) {
        if (locations == null) {
            return null;
        }
        for (DealerPortalMyAccessController.LocationOptionInfo l : locations) {
            if (l.siteCode != null && l.siteCode.equalsIgnoreCase(siteCode)) {
                return l;
            }
        }
        return null;
    }

    @IsTest
    static void dealerPrincipalCreatesLocationOnOwnAccount() {
        User portalUser = primaryPortalUser();
        Account dealer = primaryDealer();
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            DealerPortalMyAccessController.TeamDirectory dir =
                DealerPortalMyAccessController.createDealerLocation(
                    'A-Protect Newmarket 10 Davis Dr',
                    'NEW-0401',
                    '10 Davis Dr',
                    'Newmarket',
                    'ON',
                    'L3Y 2M9',
                    'Active',
                    'Shared',
                    '2026-12-01');

            DealerPortalMyAccessController.LocationOptionInfo created =
                findLocation(dir.locations, 'NEW-0401');
            System.assertNotEquals(null, created,
                'The new location must appear in the dealer location list immediately');
            System.assertEquals('A-Protect Newmarket 10 Davis Dr', created.name);
            System.assertEquals('Newmarket', created.city);
            System.assertEquals('ON', created.province);
            System.assertEquals('Shared', created.coverageType);

            DealerPortalMyAccessController.MyAccessResult res =
                DealerPortalMyAccessController.getMyAccess();
            Boolean inCoverage = false;
            for (DealerPortalMyAccessController.CoverageInfo cov : res.coverage) {
                if (cov.siteCode == 'NEW-0401') {
                    inCoverage = true;
                }
            }
            System.assertEquals(true, inCoverage,
                'The new location coverage must show on the Dealer Principal My Access panel');
        }
        Test.stopTest();

        List<Dealer_Location__c> locs = [
            SELECT Id, Name, Site_Code__c, City__c, Province__c, Street__c,
                   Postal_Code__c, Location_Status__c, Location_Key__c
            FROM Dealer_Location__c
            WHERE Site_Code__c = 'NEW-0401'
        ];
        System.assertEquals(1, locs.size(), 'A new dealer location record must be created');
        System.assertEquals('10 Davis Dr', locs[0].Street__c);
        System.assertEquals('L3Y 2M9', locs[0].Postal_Code__c);
        System.assertEquals('Active', locs[0].Location_Status__c);
        System.assertEquals('LOC-NEW-0401', locs[0].Location_Key__c);

        List<Dealer_Coverage__c> covs = [
            SELECT Id, Dealer__c, Location__c, Coverage_Type__c, Active_From__c, Active_Key__c
            FROM Dealer_Coverage__c
            WHERE Location__c = :locs[0].Id
        ];
        System.assertEquals(1, covs.size(),
            'The new location must be added under the dealer account via Dealer Coverage');
        System.assertEquals(dealer.Id, covs[0].Dealer__c,
            'Coverage must point at the running Dealer Principal dealer account');
        System.assertEquals('Shared', covs[0].Coverage_Type__c);
        System.assertEquals(Date.valueOf('2026-12-01'), covs[0].Active_From__c);
    }

    @IsTest
    static void createLocationValidatesInput() {
        User portalUser = primaryPortalUser();
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            String duplicateError = null;
            try {
                DealerPortalMyAccessController.createDealerLocation(
                    'Duplicate Site', 'TOR1', null, 'Toronto', 'ON', null,
                    'Active', 'Shared', null);
            } catch (AuraHandledException e) {
                duplicateError = e.getMessage();
            }
            System.assertNotEquals(null, duplicateError, 'A duplicate site code must be rejected');
            System.assert(duplicateError.contains('already exists'),
                'Duplicate site code should explain the conflict: ' + duplicateError);

            String nameError = null;
            try {
                DealerPortalMyAccessController.createDealerLocation(
                    '  ', 'VAL-001', null, null, null, null, null, null, null);
            } catch (AuraHandledException e) {
                nameError = e.getMessage();
            }
            System.assert(nameError != null && nameError.contains('Location name is required'),
                'A blank name must be rejected: ' + nameError);

            String siteError = null;
            try {
                DealerPortalMyAccessController.createDealerLocation(
                    'Valid Name', '', null, null, null, null, null, null, null);
            } catch (AuraHandledException e) {
                siteError = e.getMessage();
            }
            System.assert(siteError != null && siteError.contains('Site code is required'),
                'A blank site code must be rejected: ' + siteError);

            String provinceError = null;
            try {
                DealerPortalMyAccessController.createDealerLocation(
                    'Valid Name', 'VAL-002', null, null, 'XX', null, null, null, null);
            } catch (AuraHandledException e) {
                provinceError = e.getMessage();
            }
            System.assert(provinceError != null && provinceError.contains('Unknown province'),
                'An invalid province must be rejected: ' + provinceError);

            String statusError = null;
            try {
                DealerPortalMyAccessController.createDealerLocation(
                    'Valid Name', 'VAL-003', null, null, 'ON', null, 'Open', null, null);
            } catch (AuraHandledException e) {
                statusError = e.getMessage();
            }
            System.assert(statusError != null && statusError.contains('Unknown location status'),
                'An invalid location status must be rejected: ' + statusError);

            String coverageError = null;
            try {
                DealerPortalMyAccessController.createDealerLocation(
                    'Valid Name', 'VAL-004', null, null, 'ON', null, 'Active', 'Premium', null);
            } catch (AuraHandledException e) {
                coverageError = e.getMessage();
            }
            System.assert(coverageError != null && coverageError.contains('Unknown coverage type'),
                'An invalid coverage type must be rejected: ' + coverageError);

            String dateError = null;
            try {
                DealerPortalMyAccessController.createDealerLocation(
                    'Valid Name', 'VAL-005', null, null, 'ON', null, 'Active', 'Shared', 'not-a-date');
            } catch (AuraHandledException e) {
                dateError = e.getMessage();
            }
            System.assert(dateError != null && dateError.contains('not valid'),
                'An invalid date must be rejected: ' + dateError);

            String longSiteError = null;
            try {
                DealerPortalMyAccessController.createDealerLocation(
                    'Valid Name', 'ABCDEFGHIJKLMNOPQRSTUVWXYZ', null, null, null, null,
                    'Active', 'Shared', null);
            } catch (AuraHandledException e) {
                longSiteError = e.getMessage();
            }
            System.assert(longSiteError != null && longSiteError.contains('characters or fewer'),
                'An over-long site code must be rejected: ' + longSiteError);

            String longNameError = null;
            try {
                String longName = '';
                while (longName.length() < 81) {
                    longName += 'x';
                }
                DealerPortalMyAccessController.createDealerLocation(
                    longName, 'VAL-006', null, null, null, null, null, null, null);
            } catch (AuraHandledException e) {
                longNameError = e.getMessage();
            }
            System.assert(longNameError != null && longNameError.contains('characters or fewer'),
                'An over-long name must be rejected: ' + longNameError);
        }
        Test.stopTest();

        System.assertEquals(0, [
            SELECT COUNT()
            FROM Dealer_Location__c
            WHERE Site_Code__c IN ('VAL-001', 'VAL-002', 'VAL-003', 'VAL-004', 'VAL-005', 'VAL-006')
        ], 'No location may be created when validation fails');
    }

    @IsTest
    static void nonDealerPrincipalRefusedOnLocationCreateAndAssociation() {
        Contact activeContact = contactByLastName('TeamActive');
        User repUser = userForContact(activeContact.Id);
        Dealer_Location__c existingLoc = [
            SELECT Id, Site_Code__c
            FROM Dealer_Location__c
            WHERE Site_Code__c = 'TOR1'
            LIMIT 1
        ];
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(repUser) {
            Boolean createRefused = false;
            try {
                DealerPortalMyAccessController.createDealerLocation(
                    'Rep Site', 'REP-001', null, 'Toronto', 'ON', null,
                    'Active', 'Shared', null);
            } catch (AuraHandledException e) {
                createRefused = true;
                System.assert(e.getMessage().contains('Dealer Principal'),
                    'Create refusal should name the role: ' + e.getMessage());
            }
            System.assertEquals(true, createRefused,
                'A non-Dealer-Principal must not create a dealer location');

            Boolean associateRefused = false;
            try {
                DealerPortalMyAccessController.setTeamMemberLocation(
                    activeContact.Id, existingLoc.Id, true);
            } catch (AuraHandledException e) {
                associateRefused = true;
                System.assert(e.getMessage().contains('Dealer Principal'),
                    'Association refusal should name the role: ' + e.getMessage());
            }
            System.assertEquals(true, associateRefused,
                'A non-Dealer-Principal must not associate locations');
        }
        Test.stopTest();

        System.assertEquals(0, [
            SELECT COUNT()
            FROM Dealer_Location__c
            WHERE Site_Code__c = 'REP-001'
        ], 'No location may be created by a non-Dealer-Principal');
        System.assertEquals(0, [
            SELECT COUNT()
            FROM Contact_Location__c
            WHERE Contact__c = :activeContact.Id
        ], 'No contact location link may be created by a non-Dealer-Principal');
    }

    @IsTest
    static void locationFromAnotherAccountIsRefused() {
        User portalUser = primaryPortalUser();
        Contact activeContact = contactByLastName('TeamActive');
        Account otherDealer = [
            SELECT Id
            FROM Account
            WHERE Name LIKE 'Other Dealer Team Test%'
            LIMIT 1
        ];

        Dealer_Location__c otherLoc = new Dealer_Location__c(
            Name = 'Other Dealer Site',
            Site_Code__c = 'OTH-9001',
            City__c = 'Ottawa',
            Province__c = 'ON',
            Location_Status__c = 'Active'
        );
        insert otherLoc;
        insert new Dealer_Coverage__c(
            Dealer__c = otherDealer.Id,
            Location__c = otherLoc.Id,
            Coverage_Type__c = 'Shared',
            Active_From__c = Date.today()
        );
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            DealerPortalMyAccessController.TeamDirectory dir =
                DealerPortalMyAccessController.getDealerTeam();
            System.assertEquals(null, findLocation(dir.locations, 'OTH-9001'),
                'A location on another dealer account must not be offered');

            Boolean refused = false;
            try {
                DealerPortalMyAccessController.setTeamMemberLocation(
                    activeContact.Id, otherLoc.Id, true);
            } catch (AuraHandledException e) {
                refused = true;
                System.assert(e.getMessage().contains('not under your dealer account'),
                    'Cross-account location refusal should explain the boundary: ' + e.getMessage());
            }
            System.assertEquals(true, refused,
                'A location from another dealer account must be rejected');
        }
        Test.stopTest();

        System.assertEquals(0, [
            SELECT COUNT()
            FROM Contact_Location__c
            WHERE Contact__c = :activeContact.Id
              AND Location__c = :otherLoc.Id
        ], 'No link to another dealer account location may be created');
    }

    @IsTest
    static void crossAccountTargetContactIsRejectedForLocationAssignment() {
        User portalUser = primaryPortalUser();
        Contact otherDealerContact = contactByLastName('OtherDealerPortal');
        Dealer_Location__c loc = [
            SELECT Id
            FROM Dealer_Location__c
            WHERE Site_Code__c = 'TOR1'
            LIMIT 1
        ];
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            Boolean refused = false;
            try {
                DealerPortalMyAccessController.setTeamMemberLocation(
                    otherDealerContact.Id, loc.Id, true);
            } catch (AuraHandledException e) {
                refused = true;
                System.assert(e.getMessage().contains('not under your dealer account'),
                    'Cross-account target refusal should explain the boundary: ' + e.getMessage());
            }
            System.assertEquals(true, refused,
                'A contact on another dealer account must be rejected');
        }
        Test.stopTest();

        System.assertEquals(0, [
            SELECT COUNT()
            FROM Contact_Location__c
            WHERE Contact__c = :otherDealerContact.Id
        ], 'A cross-account contact must not receive any location link');
    }

    @IsTest
    static void dealerPrincipalAssociatesAndRemovesContactLocations() {
        User portalUser = primaryPortalUser();
        Contact activeContact = contactByLastName('TeamActive');
        Dealer_Location__c firstLoc = [
            SELECT Id, Site_Code__c
            FROM Dealer_Location__c
            WHERE Site_Code__c = 'TOR1'
            LIMIT 1
        ];

        // Pre-existing primary location on the teammate contact.
        insert new Contact_Location__c(
            Contact__c = activeContact.Id,
            Location__c = firstLoc.Id,
            Is_Primary__c = true,
            Active_From__c = Date.today()
        );
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            DealerPortalMyAccessController.TeamDirectory dir =
                DealerPortalMyAccessController.createDealerLocation(
                    'A-Protect Barrie 20 Essa Rd',
                    'BAR-0502',
                    '20 Essa Rd',
                    'Barrie',
                    'ON',
                    'L4N 3K4',
                    'Active',
                    'Shared',
                    null);
            DealerPortalMyAccessController.LocationOptionInfo second =
                findLocation(dir.locations, 'BAR-0502');
            System.assertNotEquals(null, second, 'The new location must be offered');

            // Add the new location to the teammate.
            dir = DealerPortalMyAccessController.setTeamMemberLocation(
                activeContact.Id, second.locationId, true);
            DealerPortalMyAccessController.TeamMemberInfo member =
                findMember(dir.members, activeContact.Id);
            System.assertNotEquals(null, member);
            System.assertEquals(2, member.locationIds.size(),
                'The contact must now have both the existing and the new location');
            System.assert(listContains(member.locationIds, second.locationId),
                'The new location must be attached to the contact');

            // Adding the same location again must not duplicate the link.
            DealerPortalMyAccessController.setTeamMemberLocation(
                activeContact.Id, second.locationId, true);
            List<Contact_Location__c> afterRepeat = DealerPortalMyAccessData.getContactLocations(
                activeContact.Id);
            System.assertEquals(2, afterRepeat.size(),
                'Adding an existing location must not duplicate the link');

            // Remove the original primary location: the new one is promoted.
            dir = DealerPortalMyAccessController.setTeamMemberLocation(
                activeContact.Id, firstLoc.Id, false);
            member = findMember(dir.members, activeContact.Id);
            System.assertEquals(1, member.locationIds.size(),
                'Removing one location must preserve the other location');
            System.assert(listContains(member.locationIds, second.locationId));

            List<Contact_Location__c> remaining =
                DealerPortalMyAccessData.getContactLocations(activeContact.Id);
            System.assertEquals(1, remaining.size(),
                'Only the remaining location link should exist');
            System.assertEquals(second.locationId, remaining[0].Location__c);
            System.assertEquals(true, remaining[0].Is_Primary__c,
                'The remaining location must be promoted to primary');

            // Removing the last location leaves no links.
            dir = DealerPortalMyAccessController.setTeamMemberLocation(
                activeContact.Id, second.locationId, false);
            member = findMember(dir.members, activeContact.Id);
            System.assertEquals(0, member.locationIds.size(), 'All locations should be removed');

            // Removing an unlinked location is a harmless no-op.
            dir = DealerPortalMyAccessController.setTeamMemberLocation(
                activeContact.Id, firstLoc.Id, false);
            System.assertEquals(0, findMember(dir.members, activeContact.Id).locationIds.size());
        }
        Test.stopTest();

        System.assertEquals(0, [
            SELECT COUNT()
            FROM Contact_Location__c
            WHERE Contact__c = :activeContact.Id
        ], 'No contact location links should remain');
    }

    @IsTest
    static void invalidLocationAndContactIdsAreRejected() {
        User portalUser = primaryPortalUser();
        Contact activeContact = contactByLastName('TeamActive');
        Contact ownContact = contactByLastName('DealerPrincipal');
        Contact noPortalContact = contactByLastName('NoPortal');
        Dealer_Location__c loc = [
            SELECT Id
            FROM Dealer_Location__c
            WHERE Site_Code__c = 'TOR1'
            LIMIT 1
        ];
        PortalApplicationAccess.resetCache();

        Test.startTest();
        System.runAs(portalUser) {
            String badLocationError = null;
            try {
                DealerPortalMyAccessController.setTeamMemberLocation(
                    activeContact.Id, 'not-a-real-id', true);
            } catch (AuraHandledException e) {
                badLocationError = e.getMessage();
            }
            System.assert(badLocationError != null && badLocationError.contains('could not be read'),
                'A malformed location id must be rejected: ' + badLocationError);

            String blankLocationError = null;
            try {
                DealerPortalMyAccessController.setTeamMemberLocation(
                    activeContact.Id, '', true);
            } catch (AuraHandledException e) {
                blankLocationError = e.getMessage();
            }
            System.assert(blankLocationError != null && blankLocationError.contains('A location is required'),
                'A blank location id must be rejected: ' + blankLocationError);

            String badContactError = null;
            try {
                DealerPortalMyAccessController.setTeamMemberLocation(
                    'not-a-real-id', loc.Id, true);
            } catch (AuraHandledException e) {
                badContactError = e.getMessage();
            }
            System.assert(badContactError != null && badContactError.contains('could not be read'),
                'A malformed contact id must be rejected: ' + badContactError);

            String ownContactError = null;
            try {
                DealerPortalMyAccessController.setTeamMemberLocation(
                    ownContact.Id, loc.Id, true);
            } catch (AuraHandledException e) {
                ownContactError = e.getMessage();
            }
            System.assert(ownContactError != null && ownContactError.contains('your own portal access'),
                'The running user own contact must be rejected: ' + ownContactError);

            String noPortalError = null;
            try {
                DealerPortalMyAccessController.setTeamMemberLocation(
                    noPortalContact.Id, loc.Id, true);
            } catch (AuraHandledException e) {
                noPortalError = e.getMessage();
            }
            System.assert(noPortalError != null && noPortalError.contains('active portal user'),
                'A contact without an active portal user must be rejected: ' + noPortalError);

            Dealer_Location__c orphanLoc = new Dealer_Location__c(
                Name = 'Uncovered Site',
                Site_Code__c = 'ORPH-0001',
                Location_Status__c = 'Active'
            );
            insert orphanLoc;
            String unknownLocationError = null;
            try {
                DealerPortalMyAccessController.setTeamMemberLocation(
                    activeContact.Id, orphanLoc.Id, true);
            } catch (AuraHandledException e) {
                unknownLocationError = e.getMessage();
            }
            System.assert(unknownLocationError != null
                && unknownLocationError.contains('not under your dealer account'),
                'A location with no coverage for the dealer must be rejected: ' + unknownLocationError);
        }
        Test.stopTest();

        System.assertEquals(0, [
            SELECT COUNT()
            FROM Contact_Location__c
            WHERE Contact__c IN (:activeContact.Id, :noPortalContact.Id)
        ], 'Invalid inputs must not create any contact location link');
        // The Dealer Principal contact already owns its @TestSetup location;
        // the refused attempts must not have added another.
        System.assertEquals(1, [
            SELECT COUNT()
            FROM Contact_Location__c
            WHERE Contact__c = :ownContact.Id
        ], 'Own contact must keep only its existing location link');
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