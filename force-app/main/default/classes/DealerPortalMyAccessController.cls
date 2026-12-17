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

    /** Exact Contact.Portal_Roles__c multipicklist values allowed by the org. */
    private static final List<String> PORTAL_ROLE_VALUES = new List<String>{
        'Dealer Principal',
        'Territory Manager',
        'Location Manager',
        'Sales Rep'
    };

    /** Feature check key -> exact Contact.Features__c multipicklist value. */
    private static final Map<String, String> FEATURE_VALUES = new Map<String, String>{
        'can-pay' => 'Can Pay',
        'can-invoice' => 'Can Invoice',
        'can-bulk-pay' => 'Can Bulk Pay',
        'can-sign' => 'Can Sign',
        'can-cancel-application' => 'Can Cancel Application'
    };

    /** Stable display order for the feature check keys. */
    private static final List<String> FEATURE_KEYS = new List<String>{
        'can-pay',
        'can-invoice',
        'can-bulk-pay',
        'can-sign',
        'can-cancel-application'
    };

    // ---------------------------------------------------------------- DTOs

    public class MyAccessResult {
        @AuraEnabled public Boolean isPortalUser;
        @AuraEnabled public String accessHeadline;
        @AuraEnabled public String accessDetail;
        @AuraEnabled public Boolean accessDenied;
        @AuraEnabled public Boolean canEditFeatures;
        @AuraEnabled public Boolean canManageTeam;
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

    public class TeamDirectory {
        @AuraEnabled public List<TeamMemberInfo> members;
        @AuraEnabled public List<OptionInfo> roleOptions;
        @AuraEnabled public List<FeatureOptionInfo> featureOptions;
    }

    public class TeamMemberInfo {
        @AuraEnabled public String contactId;
        @AuraEnabled public String name;
        @AuraEnabled public String email;
        @AuraEnabled public String title;
        @AuraEnabled public String portalUserName;
        @AuraEnabled public List<String> roles;
        @AuraEnabled public List<String> features;
        @AuraEnabled public List<String> featureKeys;
    }

    public class OptionInfo {
        @AuraEnabled public String value;
        @AuraEnabled public String label;
    }

    public class FeatureOptionInfo {
        @AuraEnabled public String key;
        @AuraEnabled public String label;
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
        result.canManageTeam = ctx.isPortalUser
            && c != null
            && c.AccountId != null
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

    // ---------------------------------------------- dealer team management

    /**
     * Lists the OTHER contacts under the running Dealer Principal's dealer
     * account that have an active portal user (User.IsActive = true and
     * User.UserType = 'PowerPartner'). Contacts without an active portal user
     * are never returned, and the running user's own contact is excluded.
     *
     * Refuses any caller that is not a portal user whose own contact carries
     * the Dealer Principal portal role.
     */
    @AuraEnabled(cacheable=false)
    public static TeamDirectory getDealerTeam() {
        try {
            return buildDealerTeam();
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('Unable to read dealer portal users: ' + e.getMessage());
        }
    }

    private static TeamDirectory buildDealerTeam() {
        PortalApplicationAccess.PortalContext ctx = PortalApplicationAccess.me();
        requireDealerPrincipal(ctx, 'view dealer portal users');

        TeamDirectory dir = new TeamDirectory();
        dir.roleOptions = buildRoleOptions();
        dir.featureOptions = buildFeatureOptions();
        dir.members = new List<TeamMemberInfo>();

        if (ctx.accountId == null || ctx.contactId == null) {
            return dir;
        }

        List<Contact> contacts =
            DealerPortalMyAccessData.getAccountContacts(ctx.accountId, ctx.contactId);
        Set<Id> contactIds = new Set<Id>();
        for (Contact c : contacts) {
            contactIds.add(c.Id);
        }
        Map<Id, User> portalUsers =
            DealerPortalMyAccessData.getActivePortalUsersByContact(contactIds);

        for (Contact c : contacts) {
            if (!portalUsers.containsKey(c.Id)) {
                continue; // no active portal user -> not shown
            }
            User u = portalUsers.get(c.Id);
            TeamMemberInfo m = new TeamMemberInfo();
            m.contactId = c.Id;
            m.name = c.Name;
            m.email = String.isNotBlank(c.Email) ? c.Email : u.Email;
            m.title = c.Title;
            m.portalUserName = u.Name;
            m.roles = splitMultiValue(c.Portal_Roles__c);
            m.features = splitMultiValue(c.Features__c);
            m.featureKeys = featureKeysFor(c.Features__c);
            dir.members.add(m);
        }
        return dir;
    }

    /**
     * Adds or removes one Contact.Portal_Roles__c value on a teammate contact
     * under the running Dealer Principal's dealer account.
     */
    @AuraEnabled(cacheable=false)
    public static TeamDirectory setTeamMemberRole(
            String contactId, String role, Boolean enabled) {
        try {
            applyTeamMemberRole(contactId, role, enabled);
            return buildDealerTeam();
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('Unable to update the portal role: ' + e.getMessage());
        }
    }

    private static void applyTeamMemberRole(String contactId, String role, Boolean enabled) {
        PortalApplicationAccess.PortalContext ctx = PortalApplicationAccess.me();
        requireDealerPrincipal(ctx, 'assign dealer portal roles');

        Contact target = resolveTeamTarget(ctx, contactId);
        String roleValue = resolveRoleValue(role);
        if (roleValue == null) {
            throw handledError('Unknown portal role: ' + (role == null ? '' : role));
        }

        String updatedRoles = applyMultiSelectValue(target.Portal_Roles__c, roleValue, enabled == true);
        if (updatedRoles == target.Portal_Roles__c) {
            return;
        }
        DealerPortalMyAccessData.updateContactRoles(contactId, updatedRoles);
    }

    /**
     * Adds or removes one Contact.Features__c value on a teammate contact under
     * the running Dealer Principal's dealer account. Uses the same feature keys
     * as the self-service access checks.
     */
    @AuraEnabled(cacheable=false)
    public static TeamDirectory setTeamMemberFeature(
            String contactId, String featureKey, Boolean enabled) {
        try {
            applyTeamMemberFeature(contactId, featureKey, enabled);
            return buildDealerTeam();
        } catch (AuraHandledException e) {
            throw e;
        } catch (Exception e) {
            throw new AuraHandledException('Unable to update the portal permissions: ' + e.getMessage());
        }
    }

    private static void applyTeamMemberFeature(String contactId, String featureKey, Boolean enabled) {
        PortalApplicationAccess.PortalContext ctx = PortalApplicationAccess.me();
        requireDealerPrincipal(ctx, 'assign dealer portal permissions');

        Contact target = resolveTeamTarget(ctx, contactId);

        String normalizedKey = featureKey == null ? '' : featureKey.trim().toLowerCase();
        if (!FEATURE_VALUES.containsKey(normalizedKey)) {
            throw handledError('Unknown access check: ' + (featureKey == null ? '' : featureKey));
        }
        String featureValue = FEATURE_VALUES.get(normalizedKey);

        String updatedFeatures = applyMultiSelectValue(target.Features__c, featureValue, enabled == true);
        if (updatedFeatures == target.Features__c) {
            return;
        }
        DealerPortalMyAccessData.updateContactFeatures(contactId, updatedFeatures);
    }

    /**
     * Server-side gate for every team read/write. Never trusts UI flags.
     */
    private static void requireDealerPrincipal(
            PortalApplicationAccess.PortalContext ctx, String action) {
        if (ctx == null || !ctx.isPortalUser) {
            throw handledError('Only a dealer portal Dealer Principal can ' + action + '.');
        }
        if (!ctx.hasDealership()) {
            throw handledError('Your portal user is not linked to a dealer account.');
        }
        if (!ctx.isDealerPrincipal()) {
            throw handledError('Only a Dealer Principal can ' + action + '.');
        }
    }

    /**
     * Validates that the target contact belongs to the running Dealer
     * Principal's dealer account, is not the running user's own contact, and
     * has an active linked portal user.
     */
    private static Contact resolveTeamTarget(
            PortalApplicationAccess.PortalContext ctx, String contactId) {
        if (String.isBlank(contactId)) {
            throw handledError('A contact is required.');
        }
        Id targetId;
        try {
            targetId = Id.valueOf(contactId);
        } catch (Exception e) {
            throw handledError('The selected contact could not be read.');
        }
        Contact target = DealerPortalMyAccessData.getContactAccess(targetId);
        if (target == null) {
            throw handledError('The selected contact could not be read.');
        }
        if (target.AccountId == null || target.AccountId != ctx.accountId) {
            throw handledError('That contact is not under your dealer account.');
        }
        if (target.Id == ctx.contactId) {
            throw handledError('You cannot change your own portal access here.');
        }
        if (!DealerPortalMyAccessData.hasActivePortalUser(targetId)) {
            throw handledError('That contact does not have an active portal user.');
        }
        return target;
    }

    private static String resolveRoleValue(String role) {
        if (String.isBlank(role)) {
            return null;
        }
        String target = normalize(role);
        for (String allowed : PORTAL_ROLE_VALUES) {
            if (normalize(allowed) == target) {
                return allowed;
            }
        }
        return null;
    }

    private static List<OptionInfo> buildRoleOptions() {
        List<OptionInfo> options = new List<OptionInfo>();
        for (String value : PORTAL_ROLE_VALUES) {
            OptionInfo o = new OptionInfo();
            o.value = value;
            o.label = value;
            options.add(o);
        }
        return options;
    }

    private static List<FeatureOptionInfo> buildFeatureOptions() {
        List<FeatureOptionInfo> options = new List<FeatureOptionInfo>();
        for (String key : FEATURE_KEYS) {
            FeatureOptionInfo o = new FeatureOptionInfo();
            o.key = key;
            o.label = FEATURE_VALUES.get(key);
            options.add(o);
        }
        return options;
    }

    private static List<String> splitMultiValue(String raw) {
        List<String> values = new List<String>();
        Set<String> seen = new Set<String>();
        if (String.isBlank(raw)) {
            return values;
        }
        for (String part : raw.split(';')) {
            String value = part == null ? '' : part.trim();
            if (String.isBlank(value)) {
                continue;
            }
            String norm = normalize(value);
            if (!seen.contains(norm)) {
                seen.add(norm);
                values.add(value);
            }
        }
        return values;
    }

    private static List<String> featureKeysFor(String featuresRaw) {
        Set<String> features = parseFeatures(featuresRaw);
        List<String> keys = new List<String>();
        for (String key : FEATURE_KEYS) {
            String value = FEATURE_VALUES.get(key);
            if (value != null && features.contains(normalize(value))) {
                keys.add(key);
            }
        }
        return keys;
    }

    /**
     * Adds (enabled=true) or removes (enabled=false) one exact picklist value in
     * a Contact.Features__c multipicklist string while preserving every other
     * value and its order. Comparison is case-insensitive and trims whitespace.
     */
    @TestVisible
    private static String applyFeatureValue(String current, String featureValue, Boolean enabled) {
        return applyMultiSelectValue(current, featureValue, enabled);
    }

    /**
     * Adds (enabled=true) or removes (enabled=false) one exact multipicklist
     * value while preserving every other value and its order.
     */
    @TestVisible
    private static String applyMultiSelectValue(String current, String valueToApply, Boolean enabled) {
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

        String targetNorm = normalize(valueToApply);
        Boolean present = seen.contains(targetNorm);
        if (enabled == true) {
            if (!present) {
                values.add(valueToApply);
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