"use strict";
/* Film collections: Marvel in order, Spider-Man, James Bond and so on.
   Loaded by loadCols() in index.html when a collection is about to be shown, and shares that page's helpers (api, qs, img, card, S...).
   COL_FILMS: title|year|IMDb id. The id is optional: without one a film is found by its title and year.
   COL_SETS:  the big ones, in the order Home shows them. Each has one or more running orders; "# Name" starts a section.
   COL_MORE:  smaller series, name|IMDb ids in release order.
   Films the person doesn't have are simply left out, and a collection needs two films to show. */
const COL_FILMS=`
Iron Man|2008
The Incredible Hulk|2008|tt0800080
Iron Man 2|2010|tt1228705
Thor|2011|tt0800369
Captain America: The First Avenger|2011|tt0458339
The Avengers|2012|tt0848228
Iron Man 3|2013|tt1300854
Thor: The Dark World|2013|tt1981115
Captain America: The Winter Soldier|2014|tt1843866
Guardians of the Galaxy|2014|tt2015381
Avengers: Age of Ultron|2015|tt2395427
Ant-Man|2015|tt0478970
Captain America: Civil War|2016|tt3498820
Doctor Strange|2016|tt1211837
Guardians of the Galaxy Vol. 2|2017|tt3896198
Spider-Man: Homecoming|2017|tt2250912
Thor: Ragnarok|2017|tt3501632
Black Panther|2018|tt1825683
Avengers: Infinity War|2018|tt4154756
Ant-Man and the Wasp|2018|tt5095030
Captain Marvel|2019|tt4154664
Avengers: Endgame|2019|tt4154796
Spider-Man: Far From Home|2019|tt6320628
Black Widow|2021|tt3480822
Shang-Chi and the Legend of the Ten Rings|2021|tt9376612
Eternals|2021|tt9032400
Spider-Man: No Way Home|2021|tt10872600
Doctor Strange in the Multiverse of Madness|2022|tt9419884
Thor: Love and Thunder|2022|tt10648342
Black Panther: Wakanda Forever|2022|tt9114286
Ant-Man and the Wasp: Quantumania|2023|tt10954600
Guardians of the Galaxy Vol. 3|2023|tt6791350
The Marvels|2023
Deadpool & Wolverine|2024|tt6263850
Captain America: Brave New World|2025
Thunderbolts*|2025|tt20969586
The Fantastic Four: First Steps|2025|tt10676052
Spider-Man: Brand New Day|2026|tt22084616
Avengers: Doomsday|2026
Spider-Man|2002|tt0145487
Spider-Man 2|2004|tt0316654
Spider-Man 3|2007|tt0413300
The Amazing Spider-Man|2012|tt0948470
The Amazing Spider-Man 2|2014|tt1872181
Spider-Man: Into the Spider-Verse|2018|tt4633694
Spider-Man: Across the Spider-Verse|2023|tt9362722
Dr. No|1962
From Russia with Love|1963
Goldfinger|1964|tt0058150
Thunderball|1965
You Only Live Twice|1967
On Her Majesty's Secret Service|1969|tt0064757
Diamonds Are Forever|1971|tt0066995
Live and Let Die|1973|tt0070328
The Man with the Golden Gun|1974
The Spy Who Loved Me|1977
Moonraker|1979
For Your Eyes Only|1981|tt0082398
Octopussy|1983|tt0086034
Never Say Never Again|1983|tt0086006
A View to a Kill|1985|tt0090264
The Living Daylights|1987|tt0093428
Licence to Kill|1989|tt0097742
GoldenEye|1995|tt0113189
Tomorrow Never Dies|1997|tt0120347
The World Is Not Enough|1999|tt0143145
Die Another Day|2002|tt0246460
Casino Royale|2006|tt0381061
Quantum of Solace|2008|tt0830515
Skyfall|2012|tt1074638
Spectre|2015|tt2379713
No Time to Die|2021|tt2382320
Star Wars|1977|tt0076759
The Empire Strikes Back|1980|tt0080684
Return of the Jedi|1983|tt0086190
The Phantom Menace|1999|tt0120915
Attack of the Clones|2002|tt0121765
Revenge of the Sith|2005|tt0121766
The Force Awakens|2015|tt2488496
Rogue One: A Star Wars Story|2016|tt3748528
The Last Jedi|2017|tt2527336
Solo: A Star Wars Story|2018|tt3778644
The Rise of Skywalker|2019|tt2527338
The Mandalorian and Grogu|2026|tt30825738
Batman|1989
Batman Returns|1992|tt0103776
Batman Forever|1995
Batman & Robin|1997
Batman Begins|2005|tt0372784
The Dark Knight|2008|tt0468569
The Dark Knight Rises|2012|tt1345836
Batman v Superman: Dawn of Justice|2016|tt2975590
Justice League|2017|tt0974015
Zack Snyder's Justice League|2021|tt12361974
The Batman|2022|tt1877830
The Lego Batman Movie|2017|tt4116284
Batman: Knightfall Part 1|2026|tt32333324
Harry Potter and the Philosopher's Stone|2001|tt0241527
Harry Potter and the Chamber of Secrets|2002
Harry Potter and the Prisoner of Azkaban|2004|tt0304141
Harry Potter and the Goblet of Fire|2005|tt0330373
Harry Potter and the Order of the Phoenix|2007|tt0373889
Harry Potter and the Half-Blood Prince|2009|tt0417741
Harry Potter and the Deathly Hallows: Part 1|2010
Harry Potter and the Deathly Hallows: Part 2|2011|tt1201607
Fantastic Beasts and Where to Find Them|2016|tt3183660
Fantastic Beasts: The Crimes of Grindelwald|2018|tt4123430
Fantastic Beasts: The Secrets of Dumbledore|2022|tt4123432
The Lord of the Rings: The Fellowship of the Ring|2001|tt0120737
The Lord of the Rings: The Two Towers|2002|tt0167261
The Lord of the Rings: The Return of the King|2003|tt0167260
The Hobbit: An Unexpected Journey|2012|tt0903624
The Hobbit: The Desolation of Smaug|2013|tt1170358
The Hobbit: The Battle of the Five Armies|2014|tt2310332
The Lord of the Rings: The War of the Rohirrim|2024|tt14824600
The Fast and the Furious|2001|tt0232500
2 Fast 2 Furious|2003|tt0322259
The Fast and the Furious: Tokyo Drift|2006|tt0463985
Fast & Furious|2009|tt1013752
Fast Five|2011|tt1596343
Fast & Furious 6|2013|tt1905041
Furious 7|2015|tt2820852
The Fate of the Furious|2017|tt4630562
Fast & Furious Presents: Hobbs & Shaw|2019|tt6806448
F9|2021|tt5433138
Fast X|2023
X-Men|2000|tt0120903
X2|2003|tt0290334
X-Men: The Last Stand|2006|tt0376994
X-Men Origins: Wolverine|2009|tt0458525
X-Men: First Class|2011|tt1270798
The Wolverine|2013|tt1430132
X-Men: Days of Future Past|2014|tt1877832
Deadpool|2016|tt1431045
X-Men: Apocalypse|2016|tt3385516
Logan|2017|tt3315342
Deadpool 2|2018|tt5463162
Dark Phoenix|2019|tt6565702
The New Mutants|2020
Mission: Impossible|1996
Mission: Impossible II|2000|tt0120755
Mission: Impossible III|2006|tt0317919
Mission: Impossible - Ghost Protocol|2011|tt1229238
Mission: Impossible - Rogue Nation|2015|tt2381249
Mission: Impossible - Fallout|2018|tt4912910
Mission: Impossible - Dead Reckoning Part One|2023|tt9603212
Mission: Impossible - The Final Reckoning|2025|tt9603208
Jurassic Park|1993|tt0107290
The Lost World: Jurassic Park|1997|tt0119567
Jurassic Park III|2001|tt0163025
Jurassic World|2015|tt0369610
Jurassic World: Fallen Kingdom|2018|tt4881806
Jurassic World Dominion|2022
Jurassic World Rebirth|2025
Man of Steel|2013|tt0770828
Suicide Squad|2016|tt1386697
Wonder Woman|2017|tt0451279
Aquaman|2018|tt1477834
Shazam!|2019|tt0448115
Birds of Prey|2020|tt7713068
Wonder Woman 1984|2020
The Suicide Squad|2021|tt6334354
Black Adam|2022|tt6443346
Shazam! Fury of the Gods|2023
The Flash|2023|tt0439572
Blue Beetle|2023
Aquaman and the Lost Kingdom|2023
Superman (2025)|2025|tt5950044
Supergirl|2026
Clayface|2026|tt34890576
Joker|2019|tt7286456
Joker: Folie à Deux|2024
Superman (1978)|1978|tt0078346
Superman II|1980
Superman III|1983
Superman IV: The Quest for Peace|1987
Superman Returns|2006|tt0348150
Toy Story|1995|tt0114709
Toy Story 2|1999|tt0120363
Toy Story 3|2010|tt0435761
Toy Story 4|2019|tt1979376
Lightyear|2022
Toy Story 5|2026|tt29355505
A Bug's Life|1998|tt0120623
Monsters, Inc.|2001|tt0198781
Finding Nemo|2003|tt0266543
The Incredibles|2004|tt0317705
Cars|2006|tt0317219
Ratatouille|2007
WALL·E|2008|tt0910970
Up|2009|tt1049413
Cars 2|2011|tt1216475
Brave|2012|tt1217209
Monsters University|2013|tt1453405
Inside Out|2015|tt2096673
The Good Dinosaur|2015
Finding Dory|2016|tt2277860
Cars 3|2017|tt3606752
Coco|2017|tt2380307
Incredibles 2|2018|tt3606756
Onward|2020|tt7146812
Soul|2020|tt2948372
Luca|2021|tt12801262
Turning Red|2022
Elemental|2023|tt15789038
Inside Out 2|2024|tt22022452
Elio|2025|tt4900148
Hoppers|2026|tt26443616
Snow White and the Seven Dwarfs|1937|tt0029583
Pinocchio|1940
Fantasia|1940
Dumbo|1941
Bambi|1942
Cinderella|1950
Alice in Wonderland|1951
Peter Pan|1953
Lady and the Tramp|1955
Sleeping Beauty|1959
One Hundred and One Dalmatians|1961
The Jungle Book|1967|tt0061852
The Aristocats|1970
Robin Hood|1973|tt0070608
The Little Mermaid|1989|tt0097757
Beauty and the Beast|1991|tt0101414
Aladdin|1992|tt0103639
The Lion King|1994|tt0110357
Pocahontas|1995|tt0114148
The Hunchback of Notre Dame|1996|tt0116583
Hercules|1997|tt0119282
Mulan|1998|tt0120762
Tarzan|1999|tt0120855
The Emperor's New Groove|2000|tt0120917
Atlantis: The Lost Empire|2001|tt0230011
Lilo & Stitch|2002
Treasure Planet|2002|tt0133240
Brother Bear|2003
Meet the Robinsons|2007|tt0396555
Bolt|2008|tt0397892
The Princess and the Frog|2009|tt0780521
Tangled|2010|tt0398286
Wreck-It Ralph|2012|tt1772341
Frozen|2013|tt2294629
Big Hero 6|2014|tt2245084
Zootopia|2016|tt2948356
Moana|2016|tt3521164
Ralph Breaks the Internet|2018
Frozen II|2019|tt4520988
Raya and the Last Dragon|2021|tt5109280
Encanto|2021|tt2953050
Moana 2|2024|tt13622970
Zootopia 2|2025|tt26443597
Nausicaä of the Valley of the Wind|1984|tt0087544
Castle in the Sky|1986|tt0092067
Grave of the Fireflies|1988|tt0095327
My Neighbor Totoro|1988|tt0096283
Kiki's Delivery Service|1989|tt0097814
Only Yesterday|1991
Porco Rosso|1992
Pom Poko|1994
Whisper of the Heart|1995|tt0113824
Princess Mononoke|1997|tt0119698
My Neighbors the Yamadas|1999
Spirited Away|2001|tt0245429
The Cat Returns|2002
Howl's Moving Castle|2004|tt0347149
Tales from Earthsea|2006
Ponyo|2008|tt0876563
The Secret World of Arrietty|2010
From Up on Poppy Hill|2011
The Wind Rises|2013|tt2013293
The Tale of The Princess Kaguya|2013|tt2576852
When Marnie Was There|2014
The Boy and the Heron|2023|tt6587046
Shrek|2001|tt0126029
Shrek 2|2004|tt0298148
Shrek the Third|2007|tt0413267
Shrek Forever After|2010|tt0892791
Puss in Boots|2011|tt0448694
Puss in Boots: The Last Wish|2022|tt3915174
Despicable Me|2010|tt1323594
Despicable Me 2|2013|tt1690953
Minions|2015|tt2293640
Despicable Me 3|2017
Minions: The Rise of Gru|2022
Despicable Me 4|2024|tt7510222
Minions & Monsters|2026|tt32890033
Alien|1979|tt0078748
Aliens|1986|tt0090605
Alien³|1992|tt0103644
Alien: Resurrection|1997|tt0118583
Prometheus|2012|tt1446714
Alien: Covenant|2017|tt2316204
Alien: Romulus|2024|tt18412256
Predator|1987|tt0093773
Predator 2|1990
Predators|2010
The Predator|2018
Prey|2022|tt11866324
Predator: Killer of Killers|2025|tt36463894
Predator: Badlands|2025|tt31227572
Godzilla|2014|tt0831387
Kong: Skull Island|2017|tt3731562
Godzilla: King of the Monsters|2019|tt3741700
Godzilla vs. Kong|2021|tt5034838
Godzilla x Kong: The New Empire|2024|tt14539740
Shin Godzilla|2016|tt4262980
Godzilla Minus One|2023|tt23289160
Rise of the Planet of the Apes|2011|tt1318514
Dawn of the Planet of the Apes|2014|tt2103281
War for the Planet of the Apes|2017|tt3450958
Kingdom of the Planet of the Apes|2024|tt11389872
The Conjuring|2013|tt1457767
Annabelle|2014
The Conjuring 2|2016|tt3065204
Annabelle: Creation|2017|tt5140878
The Nun|2018
Annabelle Comes Home|2019
The Conjuring: The Devil Made Me Do It|2021
The Nun II|2023
The Conjuring: Last Rites|2025|tt22898462
Rocky|1976|tt0075148
Rocky II|1979|tt0079817
Rocky III|1982|tt0084602
Rocky IV|1985
Rocky V|1990
Rocky Balboa|2006|tt0479143
Creed|2015|tt3076658
Creed II|2018|tt6343314
Creed III|2023|tt11145118
John Wick|2014|tt2911666
John Wick: Chapter 2|2017|tt4425200
John Wick: Chapter 3 - Parabellum|2019|tt6146586
John Wick: Chapter 4|2023|tt10366206
Ballerina|2025|tt7181546
The Hunger Games|2012|tt1392170
The Hunger Games: Catching Fire|2013|tt1951264
The Hunger Games: Mockingjay - Part 1|2014|tt1951265
The Hunger Games: Mockingjay - Part 2|2015|tt1951266
The Hunger Games: The Ballad of Songbirds & Snakes|2023|tt10545296
Star Trek: First Contact|1996|tt0117731
Star Trek|2009|tt0796366
Star Trek Into Darkness|2013|tt1408101
Star Trek Beyond|2016|tt2660888
The Bourne Identity|2002
The Bourne Supremacy|2004|tt0372183
The Bourne Ultimatum|2007|tt0440963
The Bourne Legacy|2012|tt1194173
Jason Bourne|2016|tt4196776
Transformers|2007
Transformers: Revenge of the Fallen|2009|tt1055369
Transformers: Dark of the Moon|2011|tt1399103
Transformers: Age of Extinction|2014
Transformers: The Last Knight|2017
Bumblebee|2018|tt4701182
Transformers: Rise of the Beasts|2023|tt5090568
Transformers One|2024|tt8864596
The Evil Dead|1981|tt0083907
Evil Dead II|1987|tt0092991
Army of Darkness|1992|tt0106308
Evil Dead|2013|tt1288558
Evil Dead Rise|2023|tt13345606
Evil Dead Burn|2026|tt31170389
Knives Out|2019|tt8946378
Glass Onion|2022|tt11564570
Wake Up Dead Man|2025|tt14364480`;
const COL_SETS=[
 {id:"marvel",name:"Marvel in order",also:"mcu marvel cinematic universe",orders:[
  ["Release order",`Iron Man|The Incredible Hulk|Iron Man 2|Thor|Captain America: The First Avenger|The Avengers|Iron Man 3|Thor: The Dark World|Captain America: The Winter Soldier|Guardians of the Galaxy|Avengers: Age of Ultron|Ant-Man|Captain America: Civil War|Doctor Strange|Guardians of the Galaxy Vol. 2|Spider-Man: Homecoming|Thor: Ragnarok|Black Panther|Avengers: Infinity War|Ant-Man and the Wasp|Captain Marvel|Avengers: Endgame|Spider-Man: Far From Home|Black Widow|Shang-Chi and the Legend of the Ten Rings|Eternals|Spider-Man: No Way Home|Doctor Strange in the Multiverse of Madness|Thor: Love and Thunder|Black Panther: Wakanda Forever|Ant-Man and the Wasp: Quantumania|Guardians of the Galaxy Vol. 3|The Marvels|Deadpool & Wolverine|Captain America: Brave New World|Thunderbolts*|The Fantastic Four: First Steps|Spider-Man: Brand New Day|Avengers: Doomsday`],
  ["Story order",`Captain America: The First Avenger|Captain Marvel|Iron Man|Iron Man 2|The Incredible Hulk|Thor|The Avengers|Thor: The Dark World|Iron Man 3|Captain America: The Winter Soldier|Guardians of the Galaxy|Guardians of the Galaxy Vol. 2|Avengers: Age of Ultron|Ant-Man|Captain America: Civil War|Black Widow|Black Panther|Spider-Man: Homecoming|Doctor Strange|Thor: Ragnarok|Ant-Man and the Wasp|Avengers: Infinity War|Avengers: Endgame|Shang-Chi and the Legend of the Ten Rings|Spider-Man: Far From Home|Eternals|Spider-Man: No Way Home|Doctor Strange in the Multiverse of Madness|Black Panther: Wakanda Forever|Thor: Love and Thunder|Ant-Man and the Wasp: Quantumania|Guardians of the Galaxy Vol. 3|The Marvels|Deadpool & Wolverine|Captain America: Brave New World|Thunderbolts*|The Fantastic Four: First Steps|Spider-Man: Brand New Day|Avengers: Doomsday`]]},
 {id:"spider-man",name:"Spider-Man",also:"spiderman spidey",orders:[
  ["By Spider-Man",`# Tobey Maguire|Spider-Man|Spider-Man 2|Spider-Man 3|# Andrew Garfield|The Amazing Spider-Man|The Amazing Spider-Man 2|# Tom Holland|Spider-Man: Homecoming|Spider-Man: Far From Home|Spider-Man: No Way Home|Spider-Man: Brand New Day|# Spider-Verse|Spider-Man: Into the Spider-Verse|Spider-Man: Across the Spider-Verse`],
  ["Release order",`Spider-Man|Spider-Man 2|Spider-Man 3|The Amazing Spider-Man|The Amazing Spider-Man 2|Spider-Man: Homecoming|Spider-Man: Into the Spider-Verse|Spider-Man: Far From Home|Spider-Man: No Way Home|Spider-Man: Across the Spider-Verse|Spider-Man: Brand New Day`]]},
 {id:"james-bond",name:"James Bond",also:"007 bond",orders:[
  ["Release order",`Dr. No|From Russia with Love|Goldfinger|Thunderball|You Only Live Twice|On Her Majesty's Secret Service|Diamonds Are Forever|Live and Let Die|The Man with the Golden Gun|The Spy Who Loved Me|Moonraker|For Your Eyes Only|Octopussy|Never Say Never Again|A View to a Kill|The Living Daylights|Licence to Kill|GoldenEye|Tomorrow Never Dies|The World Is Not Enough|Die Another Day|Casino Royale|Quantum of Solace|Skyfall|Spectre|No Time to Die`],
  ["By Bond",`# Sean Connery|Dr. No|From Russia with Love|Goldfinger|Thunderball|You Only Live Twice|Diamonds Are Forever|Never Say Never Again|# George Lazenby|On Her Majesty's Secret Service|# Roger Moore|Live and Let Die|The Man with the Golden Gun|The Spy Who Loved Me|Moonraker|For Your Eyes Only|Octopussy|A View to a Kill|# Timothy Dalton|The Living Daylights|Licence to Kill|# Pierce Brosnan|GoldenEye|Tomorrow Never Dies|The World Is Not Enough|Die Another Day|# Daniel Craig|Casino Royale|Quantum of Solace|Skyfall|Spectre|No Time to Die`]]},
 {id:"avengers",name:"The Avengers",also:"avengers",orders:[
  ["Release order",`The Avengers|Avengers: Age of Ultron|Avengers: Infinity War|Avengers: Endgame|Avengers: Doomsday`]]},
 {id:"star-wars",name:"Star Wars",also:"starwars jedi skywalker",orders:[
  ["Release order",`Star Wars|The Empire Strikes Back|Return of the Jedi|The Phantom Menace|Attack of the Clones|Revenge of the Sith|The Force Awakens|Rogue One: A Star Wars Story|The Last Jedi|Solo: A Star Wars Story|The Rise of Skywalker|The Mandalorian and Grogu`],
  ["Story order",`The Phantom Menace|Attack of the Clones|Revenge of the Sith|Solo: A Star Wars Story|Rogue One: A Star Wars Story|Star Wars|The Empire Strikes Back|Return of the Jedi|The Mandalorian and Grogu|The Force Awakens|The Last Jedi|The Rise of Skywalker`]]},
 {id:"batman",name:"Batman",also:"dark knight joker",orders:[
  ["By Batman",`# Michael Keaton|Batman|Batman Returns|# Val Kilmer and George Clooney|Batman Forever|Batman & Robin|# Christian Bale|Batman Begins|The Dark Knight|The Dark Knight Rises|# Ben Affleck|Batman v Superman: Dawn of Justice|Justice League|Zack Snyder's Justice League|# Robert Pattinson|The Batman|# Animated|The Lego Batman Movie|Batman: Knightfall Part 1`],
  ["Release order",`Batman|Batman Returns|Batman Forever|Batman & Robin|Batman Begins|The Dark Knight|The Dark Knight Rises|Batman v Superman: Dawn of Justice|The Lego Batman Movie|Justice League|Zack Snyder's Justice League|The Batman|Batman: Knightfall Part 1`]]},
 {id:"harry-potter",name:"Harry Potter & Fantastic Beasts",also:"hogwarts wizarding world",orders:[
  ["Release order",`Harry Potter and the Philosopher's Stone|Harry Potter and the Chamber of Secrets|Harry Potter and the Prisoner of Azkaban|Harry Potter and the Goblet of Fire|Harry Potter and the Order of the Phoenix|Harry Potter and the Half-Blood Prince|Harry Potter and the Deathly Hallows: Part 1|Harry Potter and the Deathly Hallows: Part 2|Fantastic Beasts and Where to Find Them|Fantastic Beasts: The Crimes of Grindelwald|Fantastic Beasts: The Secrets of Dumbledore`],
  ["Story order",`Fantastic Beasts and Where to Find Them|Fantastic Beasts: The Crimes of Grindelwald|Fantastic Beasts: The Secrets of Dumbledore|Harry Potter and the Philosopher's Stone|Harry Potter and the Chamber of Secrets|Harry Potter and the Prisoner of Azkaban|Harry Potter and the Goblet of Fire|Harry Potter and the Order of the Phoenix|Harry Potter and the Half-Blood Prince|Harry Potter and the Deathly Hallows: Part 1|Harry Potter and the Deathly Hallows: Part 2`]]},
 {id:"middle-earth",name:"The Lord of the Rings & The Hobbit",also:"lotr middle earth tolkien",orders:[
  ["Release order",`The Lord of the Rings: The Fellowship of the Ring|The Lord of the Rings: The Two Towers|The Lord of the Rings: The Return of the King|The Hobbit: An Unexpected Journey|The Hobbit: The Desolation of Smaug|The Hobbit: The Battle of the Five Armies|The Lord of the Rings: The War of the Rohirrim`],
  ["Story order",`The Lord of the Rings: The War of the Rohirrim|The Hobbit: An Unexpected Journey|The Hobbit: The Desolation of Smaug|The Hobbit: The Battle of the Five Armies|The Lord of the Rings: The Fellowship of the Ring|The Lord of the Rings: The Two Towers|The Lord of the Rings: The Return of the King`]]},
 {id:"fast-furious",name:"Fast & Furious",also:"fast and the furious",orders:[
  ["Release order",`The Fast and the Furious|2 Fast 2 Furious|The Fast and the Furious: Tokyo Drift|Fast & Furious|Fast Five|Fast & Furious 6|Furious 7|The Fate of the Furious|Fast & Furious Presents: Hobbs & Shaw|F9|Fast X`],
  ["Story order",`The Fast and the Furious|2 Fast 2 Furious|Fast & Furious|Fast Five|Fast & Furious 6|The Fast and the Furious: Tokyo Drift|Furious 7|The Fate of the Furious|Fast & Furious Presents: Hobbs & Shaw|F9|Fast X`]]},
 {id:"x-men",name:"X-Men, Wolverine & Deadpool",also:"xmen",orders:[
  ["Release order",`X-Men|X2|X-Men: The Last Stand|X-Men Origins: Wolverine|X-Men: First Class|The Wolverine|X-Men: Days of Future Past|Deadpool|X-Men: Apocalypse|Logan|Deadpool 2|Dark Phoenix|The New Mutants|Deadpool & Wolverine`],
  ["By hero",`# X-Men|X-Men|X2|X-Men: The Last Stand|X-Men: First Class|X-Men: Days of Future Past|X-Men: Apocalypse|Dark Phoenix|The New Mutants|# Wolverine|X-Men Origins: Wolverine|The Wolverine|Logan|# Deadpool|Deadpool|Deadpool 2|Deadpool & Wolverine`]]},
 {id:"mission-impossible",name:"Mission: Impossible",also:"mi ethan hunt",orders:[
  ["Release order",`Mission: Impossible|Mission: Impossible II|Mission: Impossible III|Mission: Impossible - Ghost Protocol|Mission: Impossible - Rogue Nation|Mission: Impossible - Fallout|Mission: Impossible - Dead Reckoning Part One|Mission: Impossible - The Final Reckoning`]]},
 {id:"jurassic",name:"Jurassic Park & World",also:"dinosaurs",orders:[
  ["Release order",`Jurassic Park|The Lost World: Jurassic Park|Jurassic Park III|Jurassic World|Jurassic World: Fallen Kingdom|Jurassic World Dominion|Jurassic World Rebirth`]]},
 {id:"dc",name:"DC films",also:"dceu dcu justice league",orders:[
  ["Release order",`# The first DC universe|Man of Steel|Batman v Superman: Dawn of Justice|Suicide Squad|Wonder Woman|Justice League|Aquaman|Shazam!|Birds of Prey|Wonder Woman 1984|Zack Snyder's Justice League|The Suicide Squad|Black Adam|Shazam! Fury of the Gods|The Flash|Blue Beetle|Aquaman and the Lost Kingdom|# The new DC universe|Superman (2025)|Supergirl|Clayface|# On their own|Joker|Joker: Folie à Deux`]]},
 {id:"superman",name:"Superman",also:"clark kent",orders:[
  ["Release order",`Superman (1978)|Superman II|Superman III|Superman IV: The Quest for Peace|Superman Returns|Man of Steel|Superman (2025)`]]},
 {id:"toy-story",name:"Toy Story",also:"",orders:[
  ["Release order",`Toy Story|Toy Story 2|Toy Story 3|Toy Story 4|Lightyear|Toy Story 5`]]},
 {id:"pixar",name:"Pixar",also:"",orders:[
  ["Release order",`Toy Story|A Bug's Life|Toy Story 2|Monsters, Inc.|Finding Nemo|The Incredibles|Cars|Ratatouille|WALL·E|Up|Toy Story 3|Cars 2|Brave|Monsters University|Inside Out|The Good Dinosaur|Finding Dory|Cars 3|Coco|Incredibles 2|Toy Story 4|Onward|Soul|Luca|Turning Red|Lightyear|Elemental|Inside Out 2|Elio|Hoppers|Toy Story 5`]]},
 {id:"disney",name:"Disney animated classics",also:"walt disney princess",orders:[
  ["Release order",`Snow White and the Seven Dwarfs|Pinocchio|Fantasia|Dumbo|Bambi|Cinderella|Alice in Wonderland|Peter Pan|Lady and the Tramp|Sleeping Beauty|One Hundred and One Dalmatians|The Jungle Book|The Aristocats|Robin Hood|The Little Mermaid|Beauty and the Beast|Aladdin|The Lion King|Pocahontas|The Hunchback of Notre Dame|Hercules|Mulan|Tarzan|The Emperor's New Groove|Atlantis: The Lost Empire|Lilo & Stitch|Treasure Planet|Brother Bear|Meet the Robinsons|Bolt|The Princess and the Frog|Tangled|Wreck-It Ralph|Frozen|Big Hero 6|Zootopia|Moana|Ralph Breaks the Internet|Frozen II|Raya and the Last Dragon|Encanto|Moana 2|Zootopia 2`]]},
 {id:"ghibli",name:"Studio Ghibli",also:"miyazaki",orders:[
  ["Release order",`Nausicaä of the Valley of the Wind|Castle in the Sky|Grave of the Fireflies|My Neighbor Totoro|Kiki's Delivery Service|Only Yesterday|Porco Rosso|Pom Poko|Whisper of the Heart|Princess Mononoke|My Neighbors the Yamadas|Spirited Away|The Cat Returns|Howl's Moving Castle|Tales from Earthsea|Ponyo|The Secret World of Arrietty|From Up on Poppy Hill|The Wind Rises|The Tale of The Princess Kaguya|When Marnie Was There|The Boy and the Heron`]]},
 {id:"shrek",name:"Shrek & Puss in Boots",also:"",orders:[
  ["Release order",`Shrek|Shrek 2|Shrek the Third|Shrek Forever After|Puss in Boots|Puss in Boots: The Last Wish`]]},
 {id:"despicable-me",name:"Despicable Me & Minions",also:"gru",orders:[
  ["Release order",`Despicable Me|Despicable Me 2|Minions|Despicable Me 3|Minions: The Rise of Gru|Despicable Me 4|Minions & Monsters`]]},
 {id:"alien-predator",name:"Alien & Predator",also:"xenomorph",orders:[
  ["By series",`# Alien|Alien|Aliens|Alien³|Alien: Resurrection|Prometheus|Alien: Covenant|Alien: Romulus|# Predator|Predator|Predator 2|Predators|The Predator|Prey|Predator: Killer of Killers|Predator: Badlands`],
  ["Alien story order",`Prometheus|Alien: Covenant|Alien|Alien: Romulus|Aliens|Alien³|Alien: Resurrection`]]},
 {id:"godzilla-kong",name:"Godzilla & Kong",also:"monsterverse",orders:[
  ["By series",`# MonsterVerse|Godzilla|Kong: Skull Island|Godzilla: King of the Monsters|Godzilla vs. Kong|Godzilla x Kong: The New Empire|# From Japan|Shin Godzilla|Godzilla Minus One`],
  ["MonsterVerse story order",`Kong: Skull Island|Godzilla|Godzilla: King of the Monsters|Godzilla vs. Kong|Godzilla x Kong: The New Empire`]]},
 {id:"planet-of-the-apes",name:"Planet of the Apes",also:"caesar",orders:[
  ["Release order",`Rise of the Planet of the Apes|Dawn of the Planet of the Apes|War for the Planet of the Apes|Kingdom of the Planet of the Apes`]]},
 {id:"conjuring",name:"The Conjuring universe",also:"annabelle nun horror",orders:[
  ["Release order",`The Conjuring|Annabelle|The Conjuring 2|Annabelle: Creation|The Nun|Annabelle Comes Home|The Conjuring: The Devil Made Me Do It|The Nun II|The Conjuring: Last Rites`],
  ["Story order",`The Nun|Annabelle: Creation|The Nun II|Annabelle|The Conjuring|Annabelle Comes Home|The Conjuring 2|The Conjuring: The Devil Made Me Do It|The Conjuring: Last Rites`]]},
 {id:"rocky",name:"Rocky & Creed",also:"balboa",orders:[
  ["Release order",`Rocky|Rocky II|Rocky III|Rocky IV|Rocky V|Rocky Balboa|Creed|Creed II|Creed III`]]},
 {id:"john-wick",name:"John Wick",also:"ballerina",orders:[
  ["Release order",`John Wick|John Wick: Chapter 2|John Wick: Chapter 3 - Parabellum|John Wick: Chapter 4|Ballerina`]]},
 {id:"hunger-games",name:"The Hunger Games",also:"katniss",orders:[
  ["Release order",`The Hunger Games|The Hunger Games: Catching Fire|The Hunger Games: Mockingjay - Part 1|The Hunger Games: Mockingjay - Part 2|The Hunger Games: The Ballad of Songbirds & Snakes`],
  ["Story order",`The Hunger Games: The Ballad of Songbirds & Snakes|The Hunger Games|The Hunger Games: Catching Fire|The Hunger Games: Mockingjay - Part 1|The Hunger Games: Mockingjay - Part 2`]]},
 {id:"star-trek",name:"Star Trek",also:"kirk spock",orders:[
  ["Release order",`Star Trek: First Contact|Star Trek|Star Trek Into Darkness|Star Trek Beyond`]]},
 {id:"bourne",name:"Bourne",also:"jason bourne",orders:[
  ["Release order",`The Bourne Identity|The Bourne Supremacy|The Bourne Ultimatum|The Bourne Legacy|Jason Bourne`]]},
 {id:"transformers",name:"Transformers",also:"autobots",orders:[
  ["Release order",`Transformers|Transformers: Revenge of the Fallen|Transformers: Dark of the Moon|Transformers: Age of Extinction|Transformers: The Last Knight|Bumblebee|Transformers: Rise of the Beasts|Transformers One`]]},
 {id:"evil-dead",name:"Evil Dead",also:"ash horror",orders:[
  ["Release order",`The Evil Dead|Evil Dead II|Army of Darkness|Evil Dead|Evil Dead Rise|Evil Dead Burn`]]},
 {id:"knives-out",name:"Knives Out",also:"benoit blanc glass onion",orders:[
  ["Release order",`Knives Out|Glass Onion|Wake Up Dead Man`]]},
];
const COL_MORE=`
28 Days Later|tt0289043 tt0463854 tt10548174 tt32141377
300|tt0416449 tt1253863
The Accountant|tt2140479 tt7068946
Ace Ventura|tt0109040 tt0112281
Addams Family|tt0101272 tt0106220
Alice in Wonderland|tt1014759 tt2567026
Austin Powers|tt0118655 tt0145660 tt0295178
Avatar|tt0499549 tt1630029 tt1757678
Back to the Future|tt0088763 tt0096874 tt0099088
Bad Boys|tt0112442 tt0172156 tt4919268
The Bad Guys|tt8115900 tt30017619
Beetlejuice|tt0094721 tt2049403
The Before trilogy|tt0112471 tt0381681 tt2209418
Beverly Hills Cop|tt0086960 tt3083016
The Black Phone|tt7144666 tt29644189
Blade|tt0120611 tt0187738
Blade Runner|tt0083658 tt1856101
Bridget Jones|tt0243155 tt32063050
Cars|tt0317219 tt1216475 tt3606752
The Christmas Chronicles|tt2990140 tt11057644
A Christmas Story|tt0085334 tt17220704
The Chronicles of Narnia|tt0499448 tt0980970
The Chronicles of Riddick|tt0134847 tt0296572 tt1411250
The Da Vinci Code|tt0382625 tt0808151 tt3062096
De Gaulle|tt35856133 tt28553375
The Devil Wears Prada|tt0458352 tt33612209
Die Hard|tt0095016 tt0099423 tt0112864
Dune|tt1160419 tt15239678
The Equalizer|tt0455944 tt3766354 tt17024450
The Expendables|tt1320253 tt1764651
Extraction|tt8936646 tt12263384
Final Destination|tt0195714 tt9619824
Finding Nemo|tt0266543 tt2277860
Freaky Friday|tt0322330 tt31956415
Frozen|tt2294629 tt4520988
Ghostbusters|tt0087332 tt4513678 tt21235248
The Girl with the Dragon Tattoo|tt1568346 tt5177088
Gladiator|tt0172495 tt9218128
The Godfather|tt0068646 tt0071562 tt0099674
Gremlins|tt0087363 tt0099700
The Hangover|tt1119646 tt1411697
Hannibal Lecter|tt0102926 tt0212985 tt0289765
Happy Gilmore|tt0116483 tt31868189
Harold & Kumar|tt0366551 tt1268799
Has Fallen|tt2302755 tt6189022
Hercule Poirot|tt3402236 tt7657566 tt22687790
Home Alone|tt0099785 tt0104431
Horrible Bosses|tt1499658 tt2170439
How to Train Your Dragon|tt0892769 tt1646971 tt2386490
The Huntsman|tt1735898 tt2381991
Ice Age|tt0268380 tt0438097 tt1080016 tt1667889
The Incredibles|tt0317705 tt3606756
Independence Day|tt0116629 tt1628841
Indiana Jones|tt0082971 tt0087469 tt0097576 tt0367882 tt1462764
Inside Out|tt2096673 tt22022452
Insidious|tt1591095 tt32393988
It|tt1396484 tt7349950
Iwo Jima|tt0418689 tt0498380
Jack Ryan|tt0105112 tt0109444
Jumanji|tt0113497 tt2283362 tt7975244
Jump Street|tt1232829 tt2294449
The Karate Kid|tt0087538 tt1155076 tt1674782
Kick-Ass|tt1250777 tt1650554
Kill Bill|tt0266697 tt0378194
Kingsman|tt2802144 tt4649466 tt6856242
Knocked Up & This Is 40|tt0478311 tt1758830
Kung Fu Panda|tt0441773 tt1302011 tt21692408
Lethal Weapon|tt0093409 tt0097733
Mad Max|tt1392190 tt12037194
Madagascar|tt0351283 tt0479952
Mamma Mia!|tt0795421 tt6911608
Mary Poppins|tt0058331 tt5028340
The Matrix|tt0133093 tt0234215 tt0242653
The Maze Runner|tt1790864 tt4046784 tt4500922
Meet the Parents|tt0212338 tt0290002
Megazone 23|tt0160521 tt0160522
Men in Black|tt0119654 tt0120912 tt1409024
Moana|tt3521164 tt13622970
Monsters, Inc.|tt0198781 tt1453405
Mortal Kombat|tt0293429 tt17490712
The Mummy|tt0120616 tt0209163
My Fault: London|tt32434379 tt36958376
The Naked Gun|tt0095705 tt3402138
National Lampoon's Vacation|tt0085995 tt0097958 tt0120434
National Treasure|tt0368891 tt0465234
Ne Zha|tt10627720 tt34956443
Night at the Museum|tt0477347 tt1078912 tt2692250
Nobody|tt7888964 tt28996126
Now You See Me|tt1670345 tt3110958
Ocean's|tt0240772 tt0349903
The Omen|tt0075005 tt5672290
Paddington|tt1109624 tt4468740 tt5822536
Pirates of the Caribbean|tt0325980 tt0383574 tt0449088 tt1298650 tt1790809
The Princess Diaries|tt0247638 tt0368933
Pusher|tt0117407 tt0396184
A Quiet Place|tt6644200 tt8332922
Rambo|tt0083944 tt0089880 tt0462499 tt1206885
Ready or Not|tt7798634 tt33978029
RED|tt1245526 tt1821694
Resident Evil|tt0120804 tt0318627 tt0432021
Scream|tt0117571 tt0120082 tt1262416 tt11245972 tt17663992
Shaft|tt0162650 tt4463894
Sherlock Holmes|tt0988045 tt1515091
The Shining|tt0081505 tt5606664
Sicario|tt3397884 tt5052474
Sin City|tt0401792 tt0458481
Sing|tt3470600 tt6467266
Sisu|tt14846026 tt31844586
Smile|tt15474916 tt29268110
The Social Network|tt1285016 tt37510326
Sonic the Hedgehog|tt3794354 tt12412888 tt18259086
Super Mario Bros.|tt6718170 tt28650488
Ted|tt1637725 tt2637276
The Terminator|tt0088247 tt0103064 tt0181852 tt0438488 tt1340138 tt6450804
Terrifier|tt10403420 tt27911000
The Thing|tt0084787 tt0905372
Three Colours|tt0108394 tt0111495
Top Gun|tt0092099 tt1745960
Trainspotting|tt0117951 tt2763304
Tron|tt0084827 tt1104001 tt6604188
Twister|tt0117998 tt12584954
Wicked|tt1262426 tt19847976
X trilogy|tt18925334 tt22048412
Zootopia|tt2948356 tt26443597`;

document.head.insertAdjacentHTML('beforeend',`<style>
.colcard .im>img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;object-position:center 25%}
.colcard .im::after{content:"";position:absolute;inset:0;background:linear-gradient(90deg,rgb(0 0 0/.72),rgb(0 0 0/.12))}
.colcard .fan{position:absolute;z-index:1;left:14px;top:12%;height:76%;display:flex}
.colcard .fan img{height:100%;aspect-ratio:2/3;object-fit:cover;border-radius:7px;background:var(--panel2);box-shadow:0 4px 14px rgb(0 0 0/.55);margin-right:-26px;position:relative}
.colcard .fan img:nth-child(1){z-index:3}.colcard .fan img:nth-child(2){z-index:2;scale:.9;transform-origin:left}.colcard .fan img:nth-child(3){z-index:1;scale:.8}
.colcard .prog{z-index:2}
.colgrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(250px,1fr));gap:22px 16px}.colgrid .card{width:auto}
@media (max-width:820px){.colgrid{grid-template-columns:1fr 1fr;gap:18px 12px}.colcard .fan{left:9px}.colcard .fan img{margin-right:-22px}}
.colfilms .card .no{position:absolute;z-index:1;left:7px;top:7px;min-width:26px;height:26px;padding:0 7px;border-radius:13px;background:rgb(0 0 0/.72);color:#fff;font-weight:800;font-size:13px;display:grid;place-items:center}
.colfilms .card.next .im{box-shadow:0 0 0 3px var(--acc)}
.dhero.coltop{min-height:min(56vh,520px)}
.colfilms h2{margin:26px 0 12px}
.colmiss{color:var(--dim);font-size:13.5px;margin:28px 0 0;max-width:80ch}
</style>`);

const COLS=(()=>{
 const films=new Map(COL_FILMS.trim().split('\n').map(l=>{const [t,y,i]=l.split('|');return[t,{t:t.replace(/ \(\d{4}\)$/,''),y:+y,i,k:i||t+y}]}));
 const sets=COL_SETS.map(s=>{
  const orders=s.orders.map(([name,l])=>({name,list:l.split('|').map(t=>t[0]==='#'?{h:t.slice(2)}:films.get(t))}));
  return{...s,orders,films:[...new Set(orders.flatMap(o=>o.list).filter(f=>!f.h))],big:true};
 });
 const byId=new Map([...films.values()].filter(f=>f.i).map(f=>[f.i,f]));
 const more=COL_MORE.trim().split('\n').map(l=>{const [name,ids]=l.split('|'),list=ids.split(' ').map(i=>byId.get(i)||{i,k:i});return{id:fold(name).replace(/ /g,'-'),name,also:'',orders:[{name:'Release order',list}],films:list}});
 return[...sets,...more];
})();

/* Which library item is which film. One light request for all films, then kept for an hour on this device. */
let colIdx=null; // {user, job}
const colKey=()=>'colIdx:'+U();
function colFind(items){
 const ids=new Map(),names=new Map(),add=(m,k,v)=>m.has(k)?m.get(k).push(v):m.set(k,[v]);
 for(const it of items){
  const v=[it.Id,/\.strm$|[\\/]\.marquee-vod[\\/]/i.test(it.Path||'')?0:1]; // 1: the file itself is on the server
  const i=it.ProviderIds?.Imdb;if(i)add(ids,i,v);
  add(names,fold(it.Name),{v,y:it.ProductionYear});if(it.OriginalTitle)add(names,fold(it.OriginalTitle),{v,y:it.ProductionYear});
 }
 const out={};
 for(const f of new Set(COLS.flatMap(c=>c.films))){
  let l=f.i?ids.get(f.i)||[]:[];
  if(!l.length&&f.t)l=(names.get(fold(f.t))||[]).filter(x=>Math.abs((x.y||0)-f.y)<=1).map(x=>x.v);
  if(l.length)out[f.k]=[...new Map([...l].sort((a,b)=>b[1]-a[1])).keys()];
 }
 return out;
}
function colIndex(fresh){
 const uid=U();
 if(!fresh&&colIdx?.user===uid&&Date.now()-colIdx.at<36e5)return colIdx.job;
 const old=!fresh&&S.get(colKey(),null);
 if(old&&Date.now()-old.at<36e5&&old.ver===VER.now){colIdx={user:uid,at:old.at,job:Promise.resolve(old.map)};return colIdx.job}
 const me=colIdx={user:uid,at:Date.now()};
 me.job=api(`/Items?${qs({userId:uid,Recursive:true,IncludeItemTypes:'Movie',Fields:'ProviderIds,Path,OriginalTitle',EnableImages:false,EnableUserData:false,EnableTotalRecordCount:false,CollapseBoxSetItems:false})}`).then(r=>{
  const map=colFind(r.Items||[]);if(auth?.userId===uid)S.set(colKey(),{at:Date.now(),ver:VER.now,map});return map;
 }).catch(e=>{if(colIdx===me)colIdx=null;throw e});
 return me.job;
}
/* The films of some collections with pictures and what's been watched. A film that is there twice counts once: the stored copy
   is the one to open, and having watched either copy counts. */
async function colLoad(sets,again){
 const map=await colIndex(again),want=[...new Set(sets.flatMap(c=>c.films).flatMap(f=>map[f.k]||[]))],got=new Map();
 const parts=[];for(let i=0;i<want.length;i+=100)parts.push(want.slice(i,i+100));
 for(const p of parts){
  const r=await api(`/Items?${qs({userId:U(),Ids:p.join(','),Fields:'Genres',ImageTypeLimit:1,EnableImageTypes:'Primary,Backdrop',EnableTotalRecordCount:false,CollapseBoxSetItems:false})}`);
  (r.Items||[]).forEach(x=>got.set(x.Id,x));
 }
 // Titles were moved or replaced since the list was made: make it again, once
 if(!again&&want.some(id=>!got.has(id)))return colLoad(sets,true);
 const kidsOnly=look.home==='kids'&&!colAll;
 const film=f=>{
  const l=(map[f.k]||[]).map(id=>got.get(id)).filter(Boolean);if(!l.length)return null;
  const best=l.find(x=>x.UserData?.PlaybackPositionTicks)||l[0],seen=l.find(x=>x.UserData?.Played);
  if(kidsOnly&&!l.some(kidLevel))return null;
  return seen&&!best.UserData?.Played&&!best.UserData?.PlaybackPositionTicks?{...best,UserData:{...best.UserData,Played:true}}:best;
 };
 return sets.map(c=>{
  const have=new Map(c.films.map(f=>[f,film(f)]).filter(x=>x[1]));
  return{...c,have,n:have.size,seen:[...have.values()].filter(x=>x.UserData?.Played).length,missing:c.films.filter(f=>f.t&&!map[f.k])};
 });
}
let colAll=false; // the little ones' home shows only their films until "Show all"
const colEnough=l=>l.filter(c=>c.n>1);
const colOrder=c=>c.orders.find(o=>o.name===S.get('colOrder:'+U(),{})[c.id])||c.orders[0];
// The films to show for one running order: [{h}] or [{f,it,no}]
function colRun(c,o){
 const out=[];let no=0;
 for(const f of o.list){if(f.h){if(out.at(-1)?.h)out.pop();out.push(f)}else if(c.have.has(f))out.push({it:c.have.get(f),no:++no})}
 if(out.at(-1)?.h)out.pop();return out;
}
// What to play: the film stopped halfway through, or the first one not watched, or the first again
function colNext(run){
 const l=run.filter(x=>x.it).map(x=>x.it);
 const half=l.filter(x=>x.UserData?.PlaybackPositionTicks).sort((a,b)=>String(b.UserData.LastPlayedDate||'').localeCompare(a.UserData.LastPlayedDate||''))[0];
 return half||l.find(x=>!x.UserData?.Played)||l[0];
}
// Pictures load as they come near the screen: the page with every collection has hundreds
function colCard(c){
 const l=[...c.have.values()],back=l.find(x=>x.BackdropImageTags?.length&&!x.UserData?.Played)||l.find(x=>x.BackdropImageTags?.length);
 const fan=colRun(c,c.orders[0]).filter(x=>x.it).map(x=>img(x.it,'Primary',200)).filter(Boolean).slice(0,3);
 return`<a class="card wide colcard" href="#/collection/${c.id}"><div class="im">${back?`<img loading="lazy" src="${img(back,'Backdrop',500)}" alt="">`:''}<div class="fan">${fan.map(u=>`<img loading="lazy" src="${u}" alt="">`).join('')}</div>${c.seen?`<div class="prog"><i style="width:${c.seen/c.n*100}%"></i></div>`:''}</div><div class="t">${esc(c.name)}</div><div class="s">${c.n} films${c.seen?` · ${c.seen===c.n?'all':c.seen} watched`:''}</div></a>`;
}
let colHome=null; // {key, at, html}: coming back to Home shouldn't ask again
async function colRow(){
 const key=U()+look.home;if(colHome?.key===key&&Date.now()-colHome.at<120000)return colHome.html;
 // The little ones' films are mostly in the smaller series, so look at all of them there
 const l=colEnough(await colLoad(look.home==='kids'?COLS:COLS.filter(c=>c.big))),html=l.length?rowWrap('Collections',l.slice(0,24).map(colCard).join(''),'','#/collections'):'';
 colHome={key,at:Date.now(),html};return html;
}
async function colsPage(){
 setNav('movies');loading();
 const l=colEnough(await colLoad(COLS));
 if(!/^#\/collections/.test(location.hash))return;
 const big=l.filter(c=>c.big),rest=l.filter(c=>!c.big),az=c=>c.name.replace(/^(The|A) /,'');
 rest.sort((a,b)=>az(a).localeCompare(az(b),undefined,{numeric:true}));
 const kid=look.home==='kids';
 main().innerHTML=`<div class="page"><h1>Collections</h1>${kid?`<div class="bar"><button class="chip ${colAll?'':'on'}" data-all="">For little ones</button><button class="chip ${colAll?'on':''}" data-all="1">Show all</button></div>`:''}
 ${big.length?`<div class="colgrid">${big.map(colCard).join('')}</div>`:''}${rest.length?`<h2 style="margin-top:34px">More series</h2><div class="colgrid">${rest.map(colCard).join('')}</div>`:''}${l.length?'':'<div class="empty">No collections yet. They appear once there are two films from the same series.</div>'}</div>`;
 $$('[data-all]').forEach(b=>b.onclick=()=>{colAll=!!b.dataset.all;colHome=null;colsPage().catch(()=>toast('Couldn’t reach the server. Try again.'))});
}
async function colPage(id){
 setNav('movies');loading();
 const set=COLS.find(c=>c.id===id);if(!set){location.replace('#/collections');return}
 const [c]=await colLoad([set]);
 if(location.hash.split('/')[2]!==id)return;
 colHome=null; // the watched counts on Home may have changed
 const draw=()=>{
  const o=colOrder(c),run=colRun(c,o),next=colNext(run),l=run.filter(x=>x.it).map(x=>x.it);
  if(!next){main().innerHTML=`<div class="page"><h1>${esc(c.name)}</h1><div class="empty">None of these films are here yet.<br><br><a class="btn" href="#/collections">All collections</a></div></div>`;return}
  const pos=next.UserData?.PlaybackPositionTicks,all=c.seen===c.n,back=[next,...l].find(x=>x.BackdropImageTags?.length);
  let h='',open=false;
  for(const x of run){
   if(x.h){h+=`${open?'</div>':''}<h2>${esc(x.h)}</h2>`;open=false;continue}
   if(!open){h+='<div class="grid">';open=true}
   let k=card(x.it).replace('<div class="im"',`<div class="im" data-no="${x.no}"`).replace(/(<div class="im"[^>]*>)/,`$1<div class="no">${x.no}</div>`);
   if(x.it===next&&!all)k=k.replace('class="card','class="card next');
   h+=k;
  }
  if(open)h+='</div>';
  main().innerHTML=`<a class="back" href="javascript:history.back()">${ic('back','width=22 height=22')}</a><section class="dhero film coltop"><div class="bg" style="background-image:url('${img(back,'Backdrop',1920)}')"></div><div class="in"><div><h3>${esc(c.name)}</h3>
  <div class="meta">${[c.n+' films',c.seen?(all?'All watched':c.seen+' watched'):'',l.every(x=>x.RunTimeTicks)&&T(l.reduce((s,x)=>s+x.RunTimeTicks,0))+' in total'].filter(Boolean).join(' · ')}</div>
  <div class="btns"><button class="btn pri" data-play="${next.Id}" data-type="Movie">${ic('play')}${pos?'Resume':all?'Start again:':'Play'} ${esc(next.Name)}</button></div></div></div></section>
  <div class="sec colfilms">${c.orders.length>1?`<div class="bar">${c.orders.map(x=>`<button class="chip ${x===o?'on':''}" data-order="${esc(x.name)}">${esc(x.name)}</button>`).join('')}</div>`:''}${h}${c.missing.length&&look.home!=='kids'?`<p class="colmiss">Not in your library: ${esc(c.missing.map(f=>f.t).join(', '))}</p>`:''}</div>`;
  $$('[data-order]').forEach(b=>b.onclick=()=>{S.set('colOrder:'+U(),{...S.get('colOrder:'+U(),{}),[c.id]:b.dataset.order});draw()});
 };
 draw();
}
/* On a film's own page: the collections it belongs to */
async function colPartOf(it){
 const box=$('#partof');if(!box||it.Type!=='Movie')return;
 const map=await colIndex(),i=it.ProviderIds?.Imdb,l=COLS.filter(c=>c.films.some(f=>f.i&&f.i===i||map[f.k]?.includes(it.Id))&&c.films.filter(f=>map[f.k]).length>1);
 if(box.isConnected&&l.length)box.innerHTML=`<div class="bar" style="margin-top:14px">${l.map(c=>`<a class="chip" href="#/collection/${c.id}">${esc(c.name)} collection</a>`).join('')}</div>`;
}
/* Search: "spiderman", "spider man collection" and "007" all find theirs */
function colMatch(v){
 const q=fold(v).replace(/\b(the|collections?|films?|movies?|series|in order|order)\b/g,'').replace(/ /g,'');if(q.length<3)return[];
 return COLS.filter(c=>{const w=fold(c.name).replace(/\bthe\b/g,'').trim(),flat=w.replace(/ /g,'');return flat.startsWith(q)||w.split(' ').some((_,i,a)=>a.slice(i).join('').startsWith(q))||c.also.split(' ').some((_,i,a)=>a.slice(i).join('').startsWith(q))});
}
async function colSearch(v){const m=colMatch(v).slice(0,8);return m.length?rowWrap('Collections',colEnough(await colLoad(m)).map(colCard).join('')):''}
