@IsTest
private class PortalApplicationAccessTest {

    private static PortalApplicationAccess.PortalContext portalContext(Id contactId, Id accountId, Id userId) {
        PortalApplicationAccess.PortalContext ctx = new PortalApplicationAccess.PortalContext();
        ctx.isPortalUser = true;
        ctx.contactId = contactId;
        ctx.accountId = accountId;
        ctx.userId = userId;
        return ctx;
    }

    /** Portal context whose Portal_Roles__c is the given multi-select string. */
    private static PortalApplicationAccess.PortalContext roleContext(
            Id contactId, Id accountId, Id userId, String rolesRaw) {
        PortalApplicationAccess.PortalContext ctx = portalContext(contactId, accountId, userId);
        ctx.roles = PortalApplicationAccess.splitMultiSelect(rolesRaw);
        return ctx;
    }

    private static Application__c buildApp(Id ownerId, Id salesRepId, Id dealerId) {
        Application__c a = new Application__c();
        a.OwnerId = ownerId;
        a.Sales_Rep__c = salesRepId;
        a.Dealer_Name__c = dealerId;
        return a;
    }

    @IsTest
    static void internalUserAlwaysPasses() {
        PortalApplicationAccess.PortalContext internal = new PortalApplicationAccess.PortalContext();
        internal.isPortalUser = false;
        internal.userId = UserInfo.getUserId();

        System.assertEquals(true,
            PortalApplicationAccess.isVisible(buildApp(null, null, null), internal),
            'Internal users are unaffected by the portal predicate');

        Application__c nullApp = null;
        System.assertEquals(false,
            PortalApplicationAccess.isVisible(nullApp, internal),
            'A null application is never visible');
    }

    /**
     * Access is role-granted: a portal user whose Contact carries no
     * Portal_Roles__c value gets nothing, even on a record attributed to them.
     */
    @IsTest
    static void emptyRolesUserIsDeniedEvenOnOwnRecord() {
        Id contactId = '003000000000001AAA';
        Id accountId = '001000000000001AAA';
        Id userId = '005000000000001AAA';

        PortalApplicationAccess.PortalContext ctx = portalContext(contactId, accountId, userId);
        System.assertEquals(0, ctx.roles.size(), 'No roles resolved');

        System.assertEquals(false,
            PortalApplicationAccess.isVisible(buildApp(userId, contactId, accountId), ctx),
            'A portal user with no role sees nothing, even their own attributed work');
    }

    @IsTest
    static void portalUserCannotSeeAnotherRepsRecord() {
        Id contactId = '003000000000001AAA';
        Id accountId = '001000000000001AAA';
        Id userId = '005000000000001AAA';
        Id otherContact = '003000000000002AAA';

        PortalApplicationAccess.PortalContext ctx =
            roleContext(contactId, accountId, userId, 'Sales Rep');

        System.assertEquals(false,
            PortalApplicationAccess.isVisible(buildApp(userId, otherContact, accountId), ctx),
            'Another rep work is not visible even to that record owner');
    }

    @IsTest
    static void blankRepFallsBackToOwnership() {
        Id contactId = '003000000000001AAA';
        Id accountId = '001000000000001AAA';
        Id userId = '005000000000001AAA';
        Id otherUser = '005000000000002AAA';

        PortalApplicationAccess.PortalContext ctx =
            roleContext(contactId, accountId, userId, 'Territory Manager');

        System.assertEquals(true,
            PortalApplicationAccess.isVisible(buildApp(userId, null, accountId), ctx),
            'A blank Sales_Rep__c on an owned record stays visible');

        System.assertEquals(false,
            PortalApplicationAccess.isVisible(buildApp(otherUser, null, accountId), ctx),
            'A blank Sales_Rep__c on somebody else record is not visible');
    }

    @IsTest
    static void dealershipBoundaryIsEnforced() {
        Id contactId = '003000000000001AAA';
        Id accountId = '001000000000001AAA';
        Id otherAccount = '001000000000002AAA';
        Id userId = '005000000000001AAA';

        PortalApplicationAccess.PortalContext ctx =
            roleContext(contactId, accountId, userId, 'Sales Rep');

        System.assertEquals(false,
            PortalApplicationAccess.isVisible(buildApp(userId, contactId, otherAccount), ctx),
            'A matching rep on another dealership record is still denied');
    }

    @IsTest
    static void portalUserWithoutContactIsDenied() {
        PortalApplicationAccess.PortalContext ctx =
            portalContext(null, null, '005000000000001AAA');

        System.assertEquals(false,
            PortalApplicationAccess.isVisible(buildApp(null, null, null), ctx),
            'A portal user with no dealership contact sees nothing');
    }

    @IsTest
    static void multiSelectParsing() {
        Set<String> roles = PortalApplicationAccess.splitMultiSelect('Dealer Principal;Territory Manager');
        System.assert(roles.contains('dealer principal'), 'Dealer Principal parsed');
        System.assert(roles.contains('territory manager'), 'Territory Manager parsed');

        Set<String> features = PortalApplicationAccess.splitMultiSelect('Can Pay;Can Invoice');
        System.assert(features.contains('can pay'), 'Can Pay parsed');
        System.assert(features.contains('can invoice'), 'Can Invoice parsed');

        System.assertEquals(0, PortalApplicationAccess.splitMultiSelect(null).size(), 'Null parses to empty');
        System.assertEquals(0, PortalApplicationAccess.splitMultiSelect('  ').size(), 'Blank parses to empty');
    }

    @IsTest
    static void internalUserIsNotGatedByFeatures() {
        PortalApplicationAccess.assertFeature('Can Invoice', 'invoicing'); // must not throw
        Boolean isInternal = (UserInfo.getUserType() != 'PowerPartner');
        System.assertEquals(true, isInternal, 'Test context runs as an internal user');
    }

    @IsTest
    static void missingIdIsRejected() {
        Boolean threw = false;
        try {
            PortalApplicationAccess.assertVisible(null);
        } catch (AuraHandledException e) {
            threw = true;
        }
        System.assertEquals(true, threw, 'A missing Id is rejected');
    }

    @IsTest
    static void scopeClauseIsEmptyForInternalUsers() {
        String clause = PortalApplicationAccess.portalScopeClause();
        System.assertEquals(true, clause == null, 'Internal users get no additional SOQL scoping');
    }

    // ------------------------------------------------ Dealer Principal scope

    /**
     * A Dealer Principal sees a colleague's application at the same dealership:
     * the record is owned by somebody else and attributed to another Contact.
     */
    @IsTest
    static void dealerPrincipalSeesColleagueApplicationAtSameDealership() {
        Id contactId = '003000000000001AAA';
        Id accountId = '001000000000001AAA';
        Id userId = '005000000000001AAA';
        Id colleagueContact = '003000000000002AAA';
        Id colleagueUser = '005000000000002AAA';

        PortalApplicationAccess.PortalContext ctx =
            roleContext(contactId, accountId, userId, 'Dealer Principal');

        System.assertEquals(true, ctx.isDealerPrincipal(), 'Role is detected');

        System.assertEquals(true,
            PortalApplicationAccess.isVisible(buildApp(colleagueUser, colleagueContact, accountId), ctx),
            'A Dealer Principal sees a colleague application at their dealership');

        System.assertEquals(true,
            PortalApplicationAccess.isVisible(buildApp(colleagueUser, null, accountId), ctx),
            'A Dealer Principal sees unattributed applications at their dealership too');
    }

    @IsTest
    static void dealerPrincipalCannotSeeAnotherDealership() {
        Id contactId = '003000000000001AAA';
        Id accountId = '001000000000001AAA';
        Id otherAccount = '001000000000002AAA';
        Id userId = '005000000000001AAA';
        Id colleagueContact = '003000000000002AAA';

        PortalApplicationAccess.PortalContext ctx =
            roleContext(contactId, accountId, userId, 'Dealer Principal');

        System.assertEquals(false,
            PortalApplicationAccess.isVisible(buildApp(userId, colleagueContact, otherAccount), ctx),
            'The dealership boundary still holds for a Dealer Principal');
    }

    @IsTest
    static void dealerPrincipalWithoutDealershipIsDenied() {
        PortalApplicationAccess.PortalContext ctx =
            roleContext(null, null, '005000000000001AAA', 'Dealer Principal');

        System.assertEquals(false,
            PortalApplicationAccess.isVisible(buildApp(null, null, null), ctx),
            'No dealership contact means no visibility, whatever the role');
    }

    /** A Sales Rep at the same dealership is still rep-scoped. */
    @IsTest
    static void salesRepAtSameDealershipCannotSeeColleagueApplication() {
        Id contactId = '003000000000001AAA';
        Id accountId = '001000000000001AAA';
        Id userId = '005000000000001AAA';
        Id colleagueContact = '003000000000002AAA';
        Id colleagueUser = '005000000000002AAA';

        PortalApplicationAccess.PortalContext ctx =
            roleContext(contactId, accountId, userId, 'Sales Rep');

        System.assertEquals(false, ctx.isDealerPrincipal(), 'Sales Rep is not a Dealer Principal');
        System.assertEquals(false,
            PortalApplicationAccess.isVisible(buildApp(colleagueUser, colleagueContact, accountId), ctx),
            'A Sales Rep does not inherit dealership-wide visibility');
        System.assertEquals(true,
            PortalApplicationAccess.isVisible(buildApp(userId, contactId, accountId), ctx),
            'A Sales Rep still sees their own attributed work');
    }

    /** Territory Manager is not a Dealer Principal: it follows the rep rule. */
    @IsTest
    static void territoryManagerFollowsRepRule() {
        Id contactId = '003000000000001AAA';
        Id accountId = '001000000000001AAA';
        Id userId = '005000000000001AAA';
        Id colleagueContact = '003000000000002AAA';
        Id colleagueUser = '005000000000002AAA';

        PortalApplicationAccess.PortalContext ctx =
            roleContext(contactId, accountId, userId, 'Territory Manager');

        System.assertEquals(false, ctx.isDealerPrincipal(), 'Territory Manager is not a Dealer Principal');
        System.assertEquals(true,
            PortalApplicationAccess.isVisible(buildApp(userId, contactId, accountId), ctx),
            'A Territory Manager sees their own attributed work');
        System.assertEquals(false,
            PortalApplicationAccess.isVisible(buildApp(colleagueUser, colleagueContact, accountId), ctx),
            'A Territory Manager does not see a colleague work');
        System.assertEquals(true,
            PortalApplicationAccess.isVisible(buildApp(userId, null, accountId), ctx),
            'A Territory Manager keeps the blank-rep ownership fallback');
    }

    /** Multi-select containing Dealer Principal is treated as Dealer Principal. */
    @IsTest
    static void multiRoleIncludingDealerPrincipalWidensScope() {
        Id contactId = '003000000000001AAA';
        Id accountId = '001000000000001AAA';
        Id userId = '005000000000001AAA';
        Id colleagueContact = '003000000000002AAA';
        Id colleagueUser = '005000000000002AAA';

        PortalApplicationAccess.PortalContext ctx =
            roleContext(contactId, accountId, userId, 'Sales Rep;Dealer Principal');

        System.assertEquals(true, ctx.isDealerPrincipal(), 'Dealer Principal found inside a multi-select');
        System.assertEquals(true,
            PortalApplicationAccess.isVisible(buildApp(colleagueUser, colleagueContact, accountId), ctx),
            'Any Dealer Principal in the role set widens scope to the dealership');
    }

    /** Casing / spacing of the stored picklist value must not matter. */
    @IsTest
    static void dealerPrincipalDetectionIsCaseInsensitive() {
        Id contactId = '003000000000001AAA';
        Id accountId = '001000000000001AAA';
        Id userId = '005000000000001AAA';

        PortalApplicationAccess.PortalContext ctx = portalContext(contactId, accountId, userId);
        ctx.roles = new Set<String>{ '  DEALER PRINCIPAL ' };

        System.assertEquals(true, ctx.isDealerPrincipal(), 'Detection ignores case and whitespace');
    }

    /** No role at all is denied outright: access is role-granted, not default-granted. */
    @IsTest
    static void blankRolesUserIsDenied() {
        Id contactId = '003000000000001AAA';
        Id accountId = '001000000000001AAA';
        Id userId = '005000000000001AAA';
        Id colleagueContact = '003000000000002AAA';
        Id colleagueUser = '005000000000002AAA';

        PortalApplicationAccess.PortalContext ctx = portalContext(contactId, accountId, userId);

        System.assertEquals(0, ctx.roles.size(), 'No roles resolved');
        System.assertEquals(false, ctx.isDealerPrincipal(), 'No role is not a Dealer Principal');
        System.assertEquals(false,
            PortalApplicationAccess.isVisible(buildApp(colleagueUser, colleagueContact, accountId), ctx),
            'A blank-roles user sees no colleague work');
        System.assertEquals(false,
            PortalApplicationAccess.isVisible(buildApp(userId, contactId, accountId), ctx),
            'A blank-roles user does not even see their own work');
        System.assertEquals(false,
            PortalApplicationAccess.isVisible(buildApp(userId, null, accountId), ctx),
            'A blank-roles user gets no blank-rep ownership fallback');
    }

    // ------------------------------------------------- scope clause parity

    @IsTest
    static void dealerPrincipalScopeClauseIsDealershipOnly() {
        PortalApplicationAccess.PortalContext ctx =
            roleContext('003000000000001AAA', '001000000000001AAA', '005000000000001AAA',
                        'Dealer Principal');

        String clause = PortalApplicationAccess.portalScopeClause(ctx);

        System.assertEquals('Dealer_Name__c = :dealerAccountId', clause,
            'A Dealer Principal list query is dealership-scoped, never rep-scoped');
        System.assertEquals(false, clause.contains('Sales_Rep__c'),
            'The dealer-principal clause must not filter on Sales_Rep__c');
    }

    @IsTest
    static void repScopeClauseStillFiltersOnAttribution() {
        PortalApplicationAccess.PortalContext ctx =
            roleContext('003000000000001AAA', '001000000000001AAA', '005000000000001AAA',
                        'Territory Manager');

        String clause = PortalApplicationAccess.portalScopeClause(ctx);

        System.assert(clause.contains('Sales_Rep__c = :repContactId'),
            'Non-principal clause keeps the rep attribution filter');
        System.assert(clause.contains('OwnerId = :meUserId'),
            'Non-principal clause keeps the blank-rep ownership fallback');
        System.assert(clause.contains('Dealer_Name__c = :dealerAccountId'),
            'Non-principal clause keeps the dealership boundary');
    }

    @IsTest
    static void scopeClauseDeniesPortalUserWithoutDealership() {
        PortalApplicationAccess.PortalContext ctx =
            roleContext(null, null, '005000000000001AAA', 'Dealer Principal');

        System.assertEquals('Id = null', PortalApplicationAccess.portalScopeClause(ctx),
            'No dealership contact means an empty list, matching the Id guard');
    }

    /** List scope must deny a portal user with a dealership but no portal role. */
    @IsTest
    static void scopeClauseDeniesPortalUserWithoutRoles() {
        PortalApplicationAccess.PortalContext ctx =
            portalContext('003000000000001AAA', '001000000000001AAA', '005000000000001AAA');

        System.assertEquals(0, ctx.roles.size(), 'No roles resolved');
        System.assertEquals('Id = null', PortalApplicationAccess.portalScopeClause(ctx),
            'An empty role set yields an empty list, matching the Id guard');
    }

    @IsTest
    static void dealerPrincipalClauseMatchesIdGuard() {
        Id contactId = '003000000000001AAA';
        Id accountId = '001000000000001AAA';
        Id userId = '005000000000001AAA';
        Id colleagueContact = '003000000000002AAA';
        Id colleagueUser = '005000000000002AAA';

        PortalApplicationAccess.PortalContext ctx =
            roleContext(contactId, accountId, userId, 'Dealer Principal');

        Application__c sameDealer = buildApp(colleagueUser, colleagueContact, accountId);
        Application__c otherDealer = buildApp(userId, contactId, '001000000000002AAA');

        // List clause admits the whole dealership; the Id guard must agree.
        System.assertEquals('Dealer_Name__c = :dealerAccountId',
            PortalApplicationAccess.portalScopeClause(ctx),
            'List scope is dealership-wide');
        System.assertEquals(true, PortalApplicationAccess.isVisible(sameDealer, ctx),
            'Guard admits a same-dealership record the list would show');
        System.assertEquals(false, PortalApplicationAccess.isVisible(otherDealer, ctx),
            'Guard rejects the other-dealership record the list would exclude');
    }
}