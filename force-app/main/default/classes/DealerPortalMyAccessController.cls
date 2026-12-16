/**
 * DealerPortalMyAccessController
 *
 * Powers the "My Access" panel of the Dealer Portal Administration page.
 * It returns ONLY the running user's own portal profile:
 *   - identity (user, contact, dealer account, profile)
 *   - effective portal role(s) from Contact.Portal_Roles__c
 *   - feature chips from Contact.Features__c (Can Pay / Can Invoice)
 *   - mapped dealer location(s) from Contact_Location__c (primary first)
 *   - dealer coverage for the user's dealer from Dealer_Coverage__c
 *   - a granted / not-granted checklist of the capabilities the portal enforces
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

    // ---------------------------------------------------------------- DTOs

    public class MyAccessResult {
        @AuraEnabled public Boolean isPortalUser;
        @AuraEnabled public String accessHeadline;
        @AuraEnabled public String accessDetail;
        @AuraEnabled public Boolean accessDenied;
        @AuraEnabled public IdentityInfo identity;
        @AuraEnabled public List<RoleInfo> roles;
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

    public class RoleInfo {
        @AuraEnabled public String value;
        @AuraEnabled public String meaning;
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

        // ---- roles
        result.roles = buildRoles(c != null ? c.Portal_Roles__c : null);

        // ---- feature chips
        result.features = buildFeatures(c != null ? c.Features__c : null);

        // ---- locations (primary first)
        result.locations = buildLocations(me.ContactId);

        // ---- dealer coverage
        result.coverage = buildCoverage(dealer != null ? dealer.Id : null);

        // ---- permission checklist
        Set<String> assignedPermissionSets = DealerPortalMyAccessData.getAssignedPermissionSetNames(userId);
        Boolean canPay = PortalApplicationAccess.hasFeature('Can Pay');
        Boolean canInvoice = PortalApplicationAccess.hasFeature('Can Invoice');
        result.checks = buildChecks(ctx.isPortalUser, canPay, canInvoice, assignedPermissionSets);

        // ---- effective record scope (same rule as the portal list view)
        ScopeInfo scope = new ScopeInfo();
        scope.label = scopeLabel(ctx);
        scope.description = scopeDescription(ctx);
        scope.dealershipWide = ctx.isPortalUser && ctx.hasDealership() && ctx.isDealerPrincipal();
        scope.visibleApplicationCount = countVisibleApplications(ctx);
        result.scope = scope;

        return result;
    }

    // ------------------------------------------------------- data builders

    @TestVisible
    private static List<RoleInfo> buildRoles(String rolesRaw) {
        List<RoleInfo> roles = new List<RoleInfo>();
        if (String.isBlank(rolesRaw)) {
            return roles;
        }
        for (String raw : rolesRaw.split(';')) {
            String value = raw == null ? '' : raw.trim();
            if (String.isBlank(value)) {
                continue;
            }
            RoleInfo info = new RoleInfo();
            info.value = value;
            info.meaning = roleMeaning(value);
            roles.add(info);
        }
        return roles;
    }

    @TestVisible
    private static String roleMeaning(String value) {
        String key = value == null ? '' : value.trim().toLowerCase();
        if (key == 'dealer principal') {
            return 'Whole dealership — sees every application at the dealership, regardless of the Sales Rep.';
        }
        if (key == 'sales rep') {
            return 'Own rep scope — sees applications where they are the Sales Rep, plus unassigned applications they own.';
        }
        if (key == 'territory manager') {
            return 'Own rep scope — same rule as Sales Rep, not dealership-wide.';
        }
        return 'Own rep scope — any non-Dealer Principal role follows the rep rule.';
    }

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
            Boolean isPortalUser,
            Boolean canPay,
            Boolean canInvoice,
            Set<String> assignedPermissionSets) {
        Set<String> assigned = assignedPermissionSets == null
            ? new Set<String>()
            : assignedPermissionSets;
        List<PermissionCheck> checks = new List<PermissionCheck>();

        checks.add(featureCheck('can-pay', 'Can Pay',
            'Make a payment / pay an invoice in the portal.',
            'Can Pay', isPortalUser, canPay));

        checks.add(featureCheck('can-invoice', 'Can Invoice',
            'Use invoicing actions in the portal.',
            'Can Invoice', isPortalUser, canInvoice));

        checks.add(permissionSetCheck('signature-pad', 'Dealer signature pad',
            'Open the dealer signature pad and sign contract documents.',
            'SIG_Portal_Signature_Pad', 'SIG Portal Signature Pad',
            isPortalUser, assigned));

        checks.add(permissionSetCheck('contract-pdf', 'Contract PDF access',
            'Read/edit the dealer registration number used on dealer portal contract PDFs.',
            'DealerPortal_Contract_PDF_Access', 'Dealer Portal Contract PDF Access',
            isPortalUser, assigned));

        checks.add(permissionSetCheck('portal-schema-read', 'Portal schema read',
            'Read the dealer location / coverage schema used by portal screens.',
            'Dealer_Portal_Schema_Read', 'Dealer Portal Schema Read',
            isPortalUser, assigned));

        checks.add(permissionSetCheck('portal-option-read', 'Portal option catalogue read',
            'Read the Option__c catalogue for dealer portal users.',
            'Dealer_Portal_Option_Read', 'Dealer Portal Option Read',
            isPortalUser, assigned));

        checks.add(permissionSetCheck('cancellation-form', 'Cancellation form',
            'Open and submit the dealer portal cancellation request.',
            'Cancellation_Portal_User', 'Cancellation Portal User',
            isPortalUser, assigned));

        checks.add(permissionSetCheck('cancellation-files', 'Cancellation signature files / PDF',
            'Store cancellation signature files, the signed cancellation PDF, and render the cancellation PDF page.',
            'Cancellation_Portal_File_Access', 'Cancellation Portal File Access',
            isPortalUser, assigned));

        return checks;
    }

    @TestVisible
    private static PermissionCheck featureCheck(
            String key, String label, String description, String feature,
            Boolean isPortalUser, Boolean featurePresent) {
        PermissionCheck check = new PermissionCheck();
        check.key = key;
        check.label = label;
        check.description = description;
        check.source = 'Contact.Features__c — ' + feature;
        if (isPortalUser != true) {
            check.granted = true;
            check.bypassed = true;
            check.detail = 'Internal user — portal feature checks do not apply.';
        } else if (featurePresent == true) {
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

    @TestVisible
    private static PermissionCheck permissionSetCheck(
            String key, String label, String description,
            String permissionSetName, String permissionSetLabel,
            Boolean isPortalUser, Set<String> assignedPermissionSets) {
        PermissionCheck check = new PermissionCheck();
        check.key = key;
        check.label = label;
        check.description = description;
        check.source = 'Permission set — ' + permissionSetLabel;
        Boolean has = assignedPermissionSets != null && assignedPermissionSets.contains(permissionSetName);
        if (isPortalUser != true) {
            check.granted = true;
            check.bypassed = true;
            check.detail = 'Internal user — portal permission-set checks do not apply.';
        } else if (has) {
            check.granted = true;
            check.bypassed = false;
            check.detail = 'Assigned via the ' + permissionSetLabel + ' permission set.';
        } else {
            check.granted = false;
            check.bypassed = false;
            check.detail = 'Not assigned — the ' + permissionSetLabel + ' permission set is missing.';
        }
        check.statusLabel = check.bypassed
            ? 'Internal user — not restricted'
            : (check.granted ? 'Granted' : 'Not granted');
        return check;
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