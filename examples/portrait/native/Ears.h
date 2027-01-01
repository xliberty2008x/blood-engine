// Included inside Renderer. Fit once before generating the surface samples.
// The existing rig carries the fitted hull, undercoat and outer veil through
// each pose, including the light pass. All original indices stay valid.
void shapePinnae(){
    check([doc[@"joints"][8] isEqual:@"Ear.R"] && [doc[@"joints"][10] isEqual:@"Ear.L"],
          @"Unexpected pinna binding");
    bloodOK(portrait_pinna(raw.data(),raw.size()));
}
