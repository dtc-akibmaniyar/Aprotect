/**
 * PortalApplicationAccess
 *
 * Single server-side access predicate for Application__c records in the dealer
 * portal (/dealerportal).
 *
 * WHY `without sharing`:
 *   This class must be able to READ an application, the Contact behind
 *   Sales_Rep__c, and that Contact's Portal_Roles__c / Features__c even when the
 *   caller's own sharing context would hide them. Sharing is therefore never
 *   relied upon here: every rule is enforced explicitly in code below.
 *
 * THE RULE (portal users only; internal users are unaffected):
 *
 *   1. Visibility of an Application__c always requires the application's
 *      Dealer_Name__c to be the running user's dealer Account (Contact behind
 *      the portal User -> AccountId). A dealership boundary is never crossed.
 *
 *   2. Inside that dealership, Contact.Portal_Roles__c decides the SCOPE:
 *
 *        a) If the role set contains 'Dealer Principal' (multi-select aware,
 *           case-insensitive), the user sees ALL applications at their
 *           dealership, regardless of Sales_Rep__c.
 *
 *        b) Otherwise (Sales Rep, Territory Manager, another role) the user is
 *           rep-scoped: the application's Sales_Rep__c must point at the running
 *           user's own Contact  -- OR --  Sales_Rep__c is blank AND the running
 *           user owns the record. The blank+owner branch exists because 19 of 50
 *           records in this org carry no Sales_Rep__c and every record created by
 *           ApplicationsListViewController.createNewApplication() starts blank.
 *
 *        Access is ROLE-GRANTED, never default-granted: a portal user whose
 *        Contact carries no Portal_Roles__c value at all is denied entirely
 *        (no scope, no list rows), even for an application attributed to them.
 *
 *   3. Capability inside the portal additionally requires the running user's
 *      Contact to carry the relevant value:
 *        - 'Can Pay'     in Features__c  -> payment actions
 *        - 'Can Invoice' in Features__c  -> invoicing actions
 *      No other role -> action matrix is defined in this org. Portal_Roles__c
 *      only ever widens READ/scope as described in rule 2; it never gates an
 *      action.
 *
 *   Features__c and Portal_Roles__c are multi-select picklists, so they can never
 *   appear in sharing rules or SOQL scope criteria. They are evaluated here.
 */
public without sharing class PortalApplicationAccess {

    /** Per-transaction cache of the running user's portal context. */
    private static PortalContext cachedContext;

    public class PortalContext {
        public Boolean isPortalUser { get; set; }
        public Id userId { get; set; }
        public Id contactId { get; set; }
        public Id accountId { get; set; }
        public Set<String> roles { get; set; }
        public Set<String> features { get; set; }

        public PortalContext() {
            this.isPortalUser = false;
            this.roles = new Set<String>();
            this.features = new Set<String>();
        }

        public Boolean hasDealership() {
            return this.contactId != null && this.accountId != null;
        }

        /**
         * True when Portal_Roles__c contains 'Dealer Principal'.
         * Case-insensitive and tolerant of values that were not produced by
         * splitMultiSelect(), so the scope rule cannot be defeated by casing.
         */
        public Boolean isDealerPrincipal() {
            if (this.roles == null) {
                return false;
            }
            for (String role : this.roles) {
                if (role != null && role.trim().toLowerCase() == 'dealer principal') {
                    return true;
                }
            }
            return false;
        }
    }

    // ---------------------------------------------------------------- context

    /**
     * Resolve (and cache) the running user's portal context.
     * Safe to call for internal users: isPortalUser is false and no portal rules apply.
     */
    public static PortalContext me() {
        if (cachedContext != null) {
            return cachedContext;
        }

        PortalContext ctx = new PortalContext();
        ctx.userId = UserInfo.getUserId();
        ctx.isPortalUser = (UserInfo.getUserType() == 'PowerPartner');

        if (ctx.isPortalUser) {
            List<User> users = [SELECT ContactId FROM User WHERE Id = :ctx.userId LIMIT 1];
            if (!users.isEmpty() && users[0].ContactId != null) {
                ctx.contactId = users[0].ContactId;
                List<Contact> contacts = [
                    SELECT AccountId, Portal_Roles__c, Features__c
                    FROM Contact
                    WHERE Id = :ctx.contactId
                    LIMIT 1
                ];
                if (!contacts.isEmpty()) {
                    ctx.accountId = contacts[0].AccountId;
                    ctx.roles = splitMultiSelect(contacts[0].Portal_Roles__c);
                    ctx.features = splitMultiSelect(contacts[0].Features__c);
                }
            }
        }

        cachedContext = ctx;
        return ctx;
    }

    public static Boolean isPortalUser() {
        return me().isPortalUser;
    }

    @TestVisible
    private static void resetCache() {
        cachedContext = null;
    }

    // -------------------------------------------------------------- predicate

    /**
     * The visibility predicate. Internal users always pass.
     * @param app  an Application__c queried with Id, OwnerId, Sales_Rep__c, Dealer_Name__c
     */
    public static Boolean isVisible(Application__c app) {
        return isVisible(app, me());
    }

    /**
     * Same predicate against an explicit context. Kept public so the rule can be
     * unit-tested without provisioning a live partner user session.
     */
    public static Boolean isVisible(Application__c app, PortalContext ctx) {
        if (app == null) {
            return false;
        }
        if (ctx == null || !ctx.isPortalUser) {
            return true;
        }
        if (!ctx.hasDealership()) {
            return false;
        }
        // (a) never cross a dealership boundary
        if (app.Dealer_Name__c != ctx.accountId) {
            return false;
        }
        // (b) access is role-granted: no portal role resolved means no scope,
        //     not the rep-scoped default.
        if (ctx.roles == null || ctx.roles.isEmpty()) {
            return false;
        }
        // (c) a Dealer Principal sees everything at their own dealership
        if (ctx.isDealerPrincipal()) {
            return true;
        }
        // (d) everybody else is rep-scoped: the rep on the record must be me ...
        if (app.Sales_Rep__c == ctx.contactId) {
            return true;
        }
        // ... or the record predates rep attribution and I still own it.
        return app.Sales_Rep__c == null && app.OwnerId == ctx.userId;
    }

    /**
     * Server-side guard for every Id-parameterised read or write on Application__c.
     * Throws AuraHandledException (never returns a silently-filtered empty set)
     * so a crafted Id cannot be probed.
     */
    public static void assertVisible(Id applicationId) {
        if (applicationId == null) {
            throw denied('Application Id is required.');
        }

        PortalContext ctx = me();
        if (!ctx.isPortalUser) {
            return; // internal users keep their existing profile-driven access
        }
        if (!ctx.hasDealership()) {
            throw denied('Your portal user is not linked to a dealership contact.');
        }

        Application__c app;
        try {
            app = [
                SELECT Id, OwnerId, Sales_Rep__c, Dealer_Name__c
                FROM Application__c
                WHERE Id = :applicationId
                LIMIT 1
            ];
        } catch (QueryException e) {
            throw denied('You do not have access to this application.');
        }
        if (!isVisible(app, ctx)) {
            throw denied('You do not have access to this application.');
        }
    }

    /**
     * Same as assertVisible, but for a write. Currently identical to the read
     * predicate; kept as a named seam so a stricter write rule can be introduced
     * without touching every caller.
     */
    public static void assertWritable(Id applicationId) {
        assertVisible(applicationId);
    }

    // ------------------------------------------------------------- capability

    public static Boolean hasFeature(String feature) {
        if (String.isBlank(feature)) {
            return false;
        }
        return me().features.contains(normalize(feature));
    }

    public static Boolean hasRole(String role) {
        if (String.isBlank(role)) {
            return false;
        }
        return me().roles.contains(normalize(role));
    }

    /** Internal users are never blocked by a portal feature flag. */
    public static void assertFeature(String feature, String actionLabel) {
        PortalContext ctx = me();
        if (!ctx.isPortalUser) {
            return;
        }
        if (!ctx.features.contains(normalize(feature))) {
            String label = String.isBlank(actionLabel) ? 'this action' : actionLabel;
            throw new AuraHandledException(
                'Your dealer profile does not permit ' + label +
                ' (missing "' + feature + '" feature).'
            );
        }
    }

    /**
     * SOQL fragment that scopes a portal user to the records isVisible() allows,
     * so list queries and Id-based guards can never disagree.
     *
     * Bind variables resolved from the calling method's scope:
     *   repContactId, meUserId, dealerAccountId
     * A Dealer Principal clause binds only dealerAccountId; the rep clause binds
     * all three, so every caller declares all three.
     *
     * Returns null for internal users (no extra scoping) or 'Id = null' when the
     * portal user has no dealership contact behind them (deny everything).
     */
    public static String portalScopeClause() {
        return portalScopeClause(me());
    }

    /** Same clause against an explicit context (testable without a partner session). */
    public static String portalScopeClause(PortalContext ctx) {
        if (ctx == null || !ctx.isPortalUser) {
            return null;
        }
        if (!ctx.hasDealership()) {
            return 'Id = null';
        }
        // Access is role-granted: no portal role resolved means an empty list,
        // matching the Id guard rather than falling back to rep scope.
        if (ctx.roles == null || ctx.roles.isEmpty()) {
            return 'Id = null';
        }
        if (ctx.isDealerPrincipal()) {
            // Whole dealership, no rep attribution filter.
            return 'Dealer_Name__c = :dealerAccountId';
        }
        return '(Sales_Rep__c = :repContactId OR (Sales_Rep__c = null AND OwnerId = :meUserId))' +
               ' AND Dealer_Name__c = :dealerAccountId';
    }

    // ------------------------------------------------------------------ utils

    /**
     * Single constructor for the portal denial exception. setMessage() keeps the
     * text readable for both Aura/LWC callers and plain Apex callers.
     */
    private static AuraHandledException denied(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }

    @TestVisible
    private static Set<String> splitMultiSelect(String raw) {
        Set<String> values = new Set<String>();
        if (String.isBlank(raw)) {
            return values;
        }
        for (String part : raw.split(';')) {
            String trimmed = part == null ? '' : part.trim();
            if (String.isNotBlank(trimmed)) {
                values.add(trimmed.toLowerCase());
            }
        }
        return values;
    }

    private static String normalize(String value) {
        return value == null ? '' : value.trim().toLowerCase();
    }
}