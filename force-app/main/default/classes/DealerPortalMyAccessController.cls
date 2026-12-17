/**
 * DealerPortalMyAccessController
 *
 * Powers the "My Access" panel of the Dealer Portal Administration page.
 * It returns ONLY the running user's own portal profile:
 *   - identity (user, contact, dealer account, profile)
 *   - feature chips from Contact.Features__c
 *     (Can Pay / Can Invoice / Can Bulk Pay / Can Sign / Can Cancel Application)
 *   - mapped dealer location(s) from Contact_Location__c (primary first)
 *   - dealer coverage for the user's dealer from Dealer_Coverage__c
 *   - a granted / not-granted checklist of the capabilities the portal enforces,
 *     each row derived ONLY from the running user's Contact.Features__c values
 *     (no permission-set reads)
 *   - the effective application record scope count, using the same
 *     PortalApplicationAccess rule the portal list view uses
 *
 * SECURITY
 *   - `with sharing` on purpose: every query is scoped to the running user's
 *     own contact / dealer / records. No method accepts a user id or a record
 *     id, so there is no way to ask for somebody else's access.
 *   - Role and feature parsing is delegated to PortalApplicationAccess so
 *     the portal's own rule stays the single source of truth.
 *
 * WHY internal users see "not restricted":
 *   PortalApplicationAccess.me().isPortalUser is false for internal users, and
 *   its helpers (assertFeature / isVisible) deliberately do not gate internal
 *   users. The checklist mirrors that effective behaviour and marks those rows
 *   as bypassed instead of falsely claiming the grant is missing.
 */
public with sharing class DealerPortalMyAccessController {

    /** Only a contact carrying this Portal_Roles__c value may edit access checks. */
    private static final String DEALER_PRINCIPAL_ROLE = 'Dealer Principal';

    /** Feature check key -> exact Contact.Features__c multipicklist value. */
    private static final Map<String, String> FEATURE_VALUES = new Map<String, String>{
        'can-pay' => 'Can Pay',
        'can-invoice' => 'Can Invoice',
        'can-bulk-pay' => 'Can Bulk Pay',
        'can-sign' => 'Can Sign',
        'can-cancel-application' => 'Can Cancel Application'
    };

    // ---------------------------------------------------------------- DTOs

    public class MyAccessResult {
        @AuraEnabled public Boolean isPortalUser;
        @AuraEnabled public String accessHeadline;
        @AuraEnabled public String accessDetail;
        @AuraEnabled public Boolean accessDenied;
        @AuraEnabled public Boolean canEditFeatures;
        @AuraEnabled public IdentityInfo identity;
        @AuraEnabled public List<FeatureInfo> features;
        @AuraEnabled public List<LocationInfo> locations;
        @AuraEnabled public List<CoverageInfo> coverage;
        @AuraEnabled public List<PermissionCheck> checks;
        @AuraEnabled public ScopeInfo scope;
    }

    public class IdentityInfo {
        @AuraEnabled public String name;
        @AuraEnabled public String contactName;
        @AuraEnabled public String email;
        @AuraEnabled public String phone;
        @AuraEnabled public String title;
        @AuraEnabled public String dealerName;
        @AuraEnabled public String dealerCode;
        @AuraEnabled public String dealershipPortalAccess;
        @AuraEnabled public String profileName;
        @AuraEnabled public String userType;
        @AuraEnabled public Boolean contactLinked;
        @AuraEnabled public Boolean dealershipLinked;
    }

    public class FeatureInfo {
        @AuraEnabled public String label;
    }

    public class LocationInfo {
        @AuraEnabled public String name;
        @AuraEnabled public String siteCode;
        @AuraEnabled public String city;
        @AuraEnabled public String province;
        @AuraEnabled public String street;
        @AuraEnabled public String postalCode;
        @AuraEnabled public String status;
        @AuraEnabled public Boolean isPrimary;
        @AuraEnabled public Boolean isActive;
        @AuraEnabled public Date activeFrom;
        @AuraEnabled public Date activeTo;
    }

    public class CoverageInfo {
        @AuraEnabled public String coverageType;
        @AuraEnabled public String locationName;
        @AuraEnabled public String siteCode;
        @AuraEnabled public String city;
        @AuraEnabled public String province;
        @AuraEnabled public Boolean isActive;
        @AuraEnabled public Date activeFrom;
        @AuraEnabled public Date activeTo;
    }

    public class PermissionCheck {
        @AuraEnabled public String key;
        @AuraEnabled public String label;
        @AuraEnabled public String description;
        @AuraEnabled public String source;
        @AuraEnabled public Boolean granted;
        @AuraEnabled public Boolean bypassed;
        @AuraEnabled public String statusLabel;
        @AuraEnabled public String detail;
    }

    public class ScopeInfo {
        @AuraEnabled public String label;
        @AuraEnabled public String description;
        @AuraEnabled public Integer visibleApplicationCount;
        @AuraEnabled public Boolean dealershipWide;
    }

    // ------------------------------------------------------------ entry point

    @AuraEnabled(cacheable=false)
    public static MyAccessResult getMyAccess() {
        try {
            return buildMyAccess();
        } catch (Exception e) {
            throw new AuraHandledException('Unable to read your portal access: ' + e.getMessage());
        }
    }

    private static MyAccessResult buildMyAccess() {
        Id userId = UserInfo.getUserId();

        List<User> users = [
            SELECT Id, Name, Email, Username, UserType, ProfileId, Profile.Name, ContactId
            FROM User
            WHERE Id = :userId
            LIMIT 1
        ];
        if (users.isEmpty()) {
            throw new AuraHandledException('Your user record could not be read.');
        }
        User me = users[0];

        PortalApplicationAccess.PortalContext ctx = PortalApplicationAccess.me();

        Contact c;
        if (me.ContactId != null) {
            List<Contact> contacts = [
                SELECT Id, Name, FirstName, LastName, Email, Phone, Title,
                       AccountId, Portal_Roles__c, Features__c
                FROM Contact
                WHERE Id = :me.ContactId
                LIMIT 1
            ];
            if (!contacts.isEmpty()) {
                c = contacts[0];
            }
        }

        Account dealer;
        if (c != null && c.AccountId != null) {
            List<Account> accounts = [
                SELECT Id, Name, Dealer_Code__c, Dealership_Portal_Access__c
                FROM Account
                WHERE Id = :c.AccountId
                LIMIT 1
            ];
            if (!accounts.isEmpty()) {
                dealer = accounts[0];
            }
        }

        MyAccessResult result = new MyAccessResult();
        result.isPortalUser = ctx.isPortalUser;
        result.accessDenied = isAccessDenied(ctx);
        result.canEditFeatures = ctx.isPortalUser
            && c != null
            && hasPortalRole(c.Portal_Roles__c, DEALER_PRINCIPAL_ROLE);
        result.accessHeadline = accessHeadline(ctx);
        result.accessDetail = accessDetail(ctx, dealer != null ? dealer.Name : null);

        // ---- identity
        IdentityInfo identity = new IdentityInfo();
        identity.name = me.Name;
        identity.contactName = c != null ? c.Name : null;
        identity.email = (c != null && String.isNotBlank(c.Email)) ? c.Email : me.Email;
        identity.phone = c != null ? c.Phone : null;
        identity.title = c != null ? c.Title : null;
        identity.dealerName = dealer != null ? dealer.Name : null;
        identity.dealerCode = dealer != null ? dealer.Dealer_Code__c : null;
        identity.dealershipPortalAccess = dealer != null ? dealer.Dealership_Portal_Access__c : null;
        identity.profileName = (me.Profile != null) ? me.Profile.Name : null;
        identity.userType = me.UserType;
        identity.contactLinked = (me.ContactId != null);
        identity.dealershipLinked = (dealer != null);
        result.identity = identity;

        // ---- feature chips
        result.features = buildFeatures(c != null ? c.Features__c : null);

        // ---- locations (primary first)
        result.locations = buildLocations(me.ContactId);

        // ---- dealer coverage
        result.coverage = buildCoverage(dealer != null ? dealer.Id : null);

        // ---- access checklist (Contact.Features__c is the only source)
        result.checks = buildChecks(ctx.isPortalUser, parseFeatures(c != null ? c.Features__c : null));

        // ---- effective record scope (same rule as the portal list view)
        ScopeInfo scope = new ScopeInfo();
        scope.label = scopeLabel(ctx);
        scope.description = scopeDescription(ctx);
        scope.dealershipWide = ctx.isPortalUser && ctx.hasDealership() && ctx.isDealerPrincipal();
        scope.visibleApplicationCount = countVisibleApplications(ctx);
        result.scope = scope;

        return result;
    }

    // ------------------------------------------------------- write entry point

    /**
     * Adds or removes one Contact.Features__c value on the RUNNING user's own
     * Contact, only when that contact carries the Dealer Principal portal role.
     * The UI flag (canEditFeatures) is never trusted: the role is re-read from
     * the Contact in this transaction before anything is written.
     *
     * Returns the refreshed MyAccessResult so the component re-renders from
     * server state (contact features + checks).
     */
    @AuraEnabled(cacheable=false)
    public static MyAccessResult setFeatureAccess(String featureKey, Boolean enabled) {
        try {
            applyFeatureAccess(featureKey, enabled);
            return buildMyAccess();
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('Unable to update your access checks: ' + e.getMessage());
        }
    }

    private static void applyFeatureAccess(String featureKey, Boolean enabled) {
        Id userId = UserInfo.getUserId();
        PortalApplicationAccess.PortalContext ctx = PortalApplicationAccess.me();
        if (ctx == null || !ctx.isPortalUser) {
            throw handledError('Only a dealer portal Dealer Principal can change access checks.');
        }

        List<User> users = [
            SELECT Id, ContactId
            FROM User
            WHERE Id = :userId
            LIMIT 1
        ];
        if (users.isEmpty() || users[0].ContactId == null) {
            throw handledError('Your user is not linked to a contact.');
        }
        Id contactId = users[0].ContactId;

        List<Contact> contacts = [
            SELECT Id, Portal_Roles__c, Features__c
            FROM Contact
            WHERE Id = :contactId
            LIMIT 1
        ];
        if (contacts.isEmpty()) {
            throw handledError('Your contact record could not be read.');
        }
        Contact c = contacts[0];

        if (!hasPortalRole(c.Portal_Roles__c, DEALER_PRINCIPAL_ROLE)) {
            throw handledError('Only a Dealer Principal can change access checks.');
        }

        String normalizedKey = featureKey == null ? '' : featureKey.trim().toLowerCase();
        if (!FEATURE_VALUES.containsKey(normalizedKey)) {
            throw handledError('Unknown access check: ' + (featureKey == null ? '' : featureKey));
        }
        String featureValue = FEATURE_VALUES.get(normalizedKey);

        String updatedFeatures = applyFeatureValue(c.Features__c, featureValue, enabled == true);
        if (updatedFeatures == c.Features__c) {
            return;
        }

        // The dealer portal profile is read-only on Contact, so this narrow
        // write lives in the without-sharing data helper, matching the portal's
        // other self-service operations. Authorization is already enforced above
        // and the contact id comes from UserInfo.getUserId(), never from the UI.
        DealerPortalMyAccessData.updateContactFeatures(contactId, updatedFeatures);
    }

    /**
     * Adds (enabled=true) or removes (enabled=false) one exact picklist value in
     * a Contact.Features__c multipicklist string while preserving every other
     * value and its order. Comparison is case-insensitive and trims whitespace.
     */
    @TestVisible
    private static String applyFeatureValue(String current, String featureValue, Boolean enabled) {
        List<String> values = new List<String>();
        Set<String> seen = new Set<String>();
        if (String.isNotBlank(current)) {
            for (String part : current.split(';')) {
                if (String.isBlank(part)) {
                    continue;
                }
                String value = part.trim();
                String norm = normalize(value);
                if (!seen.contains(norm)) {
                    seen.add(norm);
                    values.add(value);
                }
            }
        }

        String targetNorm = normalize(featureValue);
        Boolean present = seen.contains(targetNorm);
        if (enabled == true) {
            if (!present) {
                values.add(featureValue);
            }
        } else if (present) {
            List<String> remaining = new List<String>();
            for (String value : values) {
                if (normalize(value) != targetNorm) {
                    remaining.add(value);
                }
            }
            values = remaining;
        }
        return String.join(values, ';');
    }

    @TestVisible
    private static Boolean hasPortalRole(String rolesRaw, String role) {
        if (String.isBlank(rolesRaw) || String.isBlank(role)) {
            return false;
        }
        String target = normalize(role);
        for (String part : rolesRaw.split(';')) {
            if (part != null && normalize(part) == target) {
                return true;
            }
        }
        return false;
    }

    private static Set<String> parseFeatures(String featuresRaw) {
        Set<String> features = new Set<String>();
        if (String.isBlank(featuresRaw)) {
            return features;
        }
        for (String part : featuresRaw.split(';')) {
            if (String.isNotBlank(part)) {
                features.add(normalize(part));
            }
        }
        return features;
    }

    private static AuraHandledException handledError(String message) {
        AuraHandledException e = new AuraHandledException(message);
        e.setMessage(message);
        return e;
    }

    // ------------------------------------------------------- data builders

    @TestVisible
    private static List<FeatureInfo> buildFeatures(String featuresRaw) {
        List<FeatureInfo> features = new List<FeatureInfo>();
        if (String.isBlank(featuresRaw)) {
            return features;
        }
        for (String raw : featuresRaw.split(';')) {
            String value = raw == null ? '' : raw.trim();
            if (String.isBlank(value)) {
                continue;
            }
            FeatureInfo info = new FeatureInfo();
            info.label = value;
            features.add(info);
        }
        return features;
    }

    private static List<LocationInfo> buildLocations(Id contactId) {
        List<LocationInfo> locations = new List<LocationInfo>();
        if (contactId == null) {
            return locations;
        }
        for (Contact_Location__c cl : DealerPortalMyAccessData.getContactLocations(contactId)) {
            LocationInfo info = new LocationInfo();
            info.name = cl.Location__r != null ? cl.Location__r.Name : cl.Name;
            if (cl.Location__r != null) {
                info.siteCode = cl.Location__r.Site_Code__c;
                info.city = cl.Location__r.City__c;
                info.province = cl.Location__r.Province__c;
                info.street = cl.Location__r.Street__c;
                info.postalCode = cl.Location__r.Postal_Code__c;
                info.status = cl.Location__r.Location_Status__c;
            }
            info.isPrimary = cl.Is_Primary__c == true;
            info.isActive = cl.Is_Active__c == true;
            info.activeFrom = cl.Active_From__c;
            info.activeTo = cl.Active_To__c;
            locations.add(info);
        }
        return locations;
    }

    private static List<CoverageInfo> buildCoverage(Id dealerAccountId) {
        List<CoverageInfo> coverage = new List<CoverageInfo>();
        if (dealerAccountId == null) {
            return coverage;
        }
        for (Dealer_Coverage__c dc : DealerPortalMyAccessData.getDealerCoverage(dealerAccountId)) {
            CoverageInfo info = new CoverageInfo();
            info.coverageType = dc.Coverage_Type__c;
            info.locationName = dc.Location__r != null ? dc.Location__r.Name : null;
            if (dc.Location__r != null) {
                info.siteCode = dc.Location__r.Site_Code__c;
                info.city = dc.Location__r.City__c;
                info.province = dc.Location__r.Province__c;
            }
            info.isActive = dc.Is_Active__c == true;
            info.activeFrom = dc.Active_From__c;
            info.activeTo = dc.Active_To__c;
            coverage.add(info);
        }
        return coverage;
    }

    // ------------------------------------------------- permission checklist

    @TestVisible
    private static List<PermissionCheck> buildChecks(
            Boolean isPortalUser, Set<String> features) {
        Set<String> normalized = new Set<String>();
        if (features != null) {
            for (String value : features) {
                if (String.isNotBlank(value)) {
                    normalized.add(normalize(value));
                }
            }
        }
        List<PermissionCheck> checks = new List<PermissionCheck>();

        checks.add(featureCheck('can-pay', 'Can Pay',
            'Make a payment / pay an invoice in the portal.',
            'Can Pay', isPortalUser, normalized));

        checks.add(featureCheck('can-invoice', 'Can Invoice',
            'Use invoicing actions in the portal.',
            'Can Invoice', isPortalUser, normalized));

        checks.add(featureCheck('can-bulk-pay', 'Can Bulk Pay',
            'Pay several invoices at once from the portal.',
            'Can Bulk Pay', isPortalUser, normalized));

        checks.add(featureCheck('can-sign', 'Can Sign',
            'Open the dealer signature pad and sign contract documents.',
            'Can Sign', isPortalUser, normalized));

        checks.add(featureCheck('can-cancel-application', 'Can Cancel Application',
            'Open and submit a dealer portal cancellation request.',
            'Can Cancel Application', isPortalUser, normalized));

        return checks;
    }

    @TestVisible
    private static PermissionCheck featureCheck(
            String key, String label, String description, String feature,
            Boolean isPortalUser, Set<String> features) {
        PermissionCheck check = new PermissionCheck();
        check.key = key;
        check.label = label;
        check.description = description;
        check.source = 'Contact.Features__c — ' + feature;
        Boolean featurePresent = features != null && features.contains(normalize(feature));
        if (isPortalUser != true) {
            check.granted = true;
            check.bypassed = true;
            check.detail = 'Internal user — portal feature checks do not apply.';
        } else if (featurePresent) {
            check.granted = true;
            check.bypassed = false;
            check.detail = 'Feature "' + feature + '" is present on your contact.';
        } else {
            check.granted = false;
            check.bypassed = false;
            check.detail = 'Feature "' + feature + '" is missing from your contact.';
        }
        check.statusLabel = check.bypassed
            ? 'Internal user — not restricted'
            : (check.granted ? 'Granted' : 'Not granted');
        return check;
    }

    private static String normalize(String value) {
        return value == null ? '' : value.trim().toLowerCase();
    }

    // ------------------------------------------------------------- access copy

    @TestVisible
    private static Boolean isAccessDenied(PortalApplicationAccess.PortalContext ctx) {
        if (ctx == null || !ctx.isPortalUser) {
            return false;
        }
        return !ctx.hasDealership() || ctx.roles == null || ctx.roles.isEmpty();
    }

    @TestVisible
    private static String accessHeadline(PortalApplicationAccess.PortalContext ctx) {
        if (ctx == null || !ctx.isPortalUser) {
            return 'Internal user — portal restrictions do not apply';
        }
        if (!ctx.hasDealership()) {
            return 'No dealership contact linked — no access';
        }
        if (ctx.roles == null || ctx.roles.isEmpty()) {
            return 'No role assigned — no access';
        }
        if (ctx.isDealerPrincipal()) {
            return 'Dealer Principal — whole dealership access';
        }
        return 'Rep-scoped portal access';
    }

    @TestVisible
    private static String accessDetail(
            PortalApplicationAccess.PortalContext ctx, String dealerName) {
        String dealer = String.isBlank(dealerName) ? 'your dealership' : dealerName;
        if (ctx == null || !ctx.isPortalUser) {
            return 'Your user is not a dealer portal (Partner Community) user. Portal role, feature and scope checks are shown as not restricted because they do not apply to internal users.';
        }
        if (!ctx.hasDealership()) {
            return 'Your portal user is not linked to a Contact with a dealer Account, so the portal cannot resolve any applications.';
        }
        if (ctx.roles == null || ctx.roles.isEmpty()) {
            return 'Your contact has no Portal_Roles__c value. The portal is role-granted: without a role you have no portal scope and no applications, even records assigned to you.';
        }
        if (ctx.isDealerPrincipal()) {
            return 'You see every application at ' + dealer + '.';
        }
        return 'You see only applications where you are the Sales Rep, plus unassigned applications you own, within ' + dealer + '.';
    }

    @TestVisible
    private static String scopeLabel(PortalApplicationAccess.PortalContext ctx) {
        if (ctx == null || !ctx.isPortalUser) {
            return 'Internal user';
        }
        if (!ctx.hasDealership()) {
            return 'No access';
        }
        if (ctx.roles == null || ctx.roles.isEmpty()) {
            return 'No access';
        }
        if (ctx.isDealerPrincipal()) {
            return 'Whole dealership';
        }
        return 'Own rep scope';
    }

    @TestVisible
    private static String scopeDescription(PortalApplicationAccess.PortalContext ctx) {
        if (ctx == null || !ctx.isPortalUser) {
            return 'Internal users are not restricted by the dealer portal scope rule.';
        }
        if (!ctx.hasDealership()) {
            return 'No dealership contact is linked to this portal user.';
        }
        if (ctx.roles == null || ctx.roles.isEmpty()) {
            return 'No portal role is assigned, so no applications are in scope.';
        }
        if (ctx.isDealerPrincipal()) {
            return 'Every application whose Dealer is your dealership account.';
        }
        return 'Applications where you are the Sales Rep, plus unassigned applications you own, at your dealership.';
    }

    /**
     * Counts Application__c records the running context can see, using the exact
     * SOQL clause the portal list view uses (PortalApplicationAccess.portalScopeClause).
     * Internal users have no extra clause and count what they can read.
     */
    @TestVisible
    private static Integer countVisibleApplications(PortalApplicationAccess.PortalContext ctx) {
        return DealerPortalMyAccessData.countApplicationsInScope(ctx);
    }
}